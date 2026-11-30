import XCTest
import GRDB
@testable import Banjoman

/// Practice log suite for ban-02f.4.
///
/// The acceptance criteria are behavioural: a manual entry appears immediately
/// through `ValueObservation` (nothing here refreshes the model after a write),
/// and closing a player session logs the time actually played. The playback
/// side runs against a real `AVMIDIPlayer` with an injected clock, so the
/// logged duration is asserted without waiting for wall-clock time.
@MainActor
final class PracticeLogTests: XCTestCase {

    private var database: AppDatabase!
    private var models: [PracticeLogViewModel] = []
    private var tempDirectory: URL!

    override func setUpWithError() throws {
        database = try AppDatabase.inMemory()
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BanjomanPracticeLog-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        for model in models { model.stopObserving() }
        models = []
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
        database = nil
        super.tearDown()
    }

    private func makeModel() async -> PracticeLogViewModel {
        let model = PracticeLogViewModel(database: database)
        models.append(model)
        await waitUntil { model.sessionsQuery.isLoaded }
        return model
    }

    // MARK: - Acceptance criterion 1: a manual entry appears immediately

    func testManualEntryAppearsImmediatelyViaValueObservation() async throws {
        let model = await makeModel()
        XCTAssertTrue(model.isEmpty)

        let song = try await SongRepository(database: database)
            .add(Song(title: "Cripple Creek", filePath: "cripple.mid", fileFormat: "mid"))
        let songID = try XCTUnwrap(song.id)
        await waitUntil { model.songsQuery.value.count == 1 }

        let date = Date(timeIntervalSince1970: 1_700_000_000)
        model.beginNewSession(at: date)
        var draft = try XCTUnwrap(model.draft)
        draft.minutes = 45
        draft.notes = "  Warm-up rolls  "
        draft.linkedSongID = songID

        let saved = try await model.save(draft)

        // No reload, no re-fetch: the observation alone has to deliver the row.
        await waitUntil { model.sessionsQuery.value.count == 1 }
        XCTAssertNil(model.draft, "saving closes the modal")
        XCTAssertEqual(model.lastSavedSessionID, saved.id)
        let session = try XCTUnwrap(model.sessions.first)
        XCTAssertEqual(session.id, saved.id)
        XCTAssertEqual(session.date, date)
        XCTAssertEqual(session.durationSeconds, 2_700)
        XCTAssertEqual(session.notes, "Warm-up rolls", "notes are trimmed")
        XCTAssertEqual(session.songId, songID)
        XCTAssertNil(session.lessonId)
        XCTAssertEqual(model.subject(for: session), "Cripple Creek")
        XCTAssertEqual(model.totalDurationSeconds, 2_700)
        XCTAssertEqual(model.durationSeconds(onDayContaining: date), 2_700)
        XCTAssertEqual(PracticeLogViewModel.formattedDuration(seconds: 2_700), "45 min")
        XCTAssertNil(model.errorMessage)
    }

    func testSessionsListNewestFirst() async throws {
        let model = await makeModel()
        let repository = PractiseRepository(database: database)
        let older = Date(timeIntervalSince1970: 1_700_000_000)
        try await repository.addSession(PractiseSession(date: older, durationSeconds: 600))
        try await repository.addSession(
            PractiseSession(date: older.addingTimeInterval(86_400), durationSeconds: 900))

        await waitUntil { model.sessions.count == 2 }
        XCTAssertEqual(model.sessions.map(\.durationSeconds), [900, 600])
        XCTAssertEqual(model.totalDurationSeconds, 1_500)
    }

    // MARK: - Editing and deleting

    func testEditingASessionUpdatesInsteadOfDuplicating() async throws {
        let model = await makeModel()
        model.beginNewSession()
        var draft = try XCTUnwrap(model.draft)
        draft.minutes = 20
        try await model.save(draft)
        await waitUntil { model.sessions.count == 1 }

        let stored = try XCTUnwrap(model.sessions.first)
        model.beginEditing(stored)
        var edit = try XCTUnwrap(model.draft)
        XCTAssertTrue(edit.isEditing)
        XCTAssertEqual(edit.minutes, 20)
        edit.minutes = 60
        try await model.save(edit)

        await waitUntil { model.sessions.first?.durationSeconds == 3_600 }
        XCTAssertEqual(model.sessions.count, 1, "an edit must not insert a second row")
        let count = try await PractiseRepository(database: database).sessionCount()
        XCTAssertEqual(count, 1)
    }

    func testDeletingASessionRemovesItFromTheList() async throws {
        let model = await makeModel()
        model.beginNewSession()
        try await model.save(try XCTUnwrap(model.draft))
        await waitUntil { model.sessions.count == 1 }
        let id = try XCTUnwrap(model.sessions.first?.id)

        let deleted = try await model.deleteSession(id: id)

        XCTAssertTrue(deleted)
        await waitUntil { model.sessions.isEmpty }
        XCTAssertTrue(model.isEmpty)
    }

    func testSessionCanLinkALessonInsteadOfASong() async throws {
        let model = await makeModel()
        let repository = LessonRepository(database: database)
        let lesson = try await repository.add(
            Lesson(title: "The Forward Roll", module: "rolls", sortOrder: 1))
        let lessonID = try XCTUnwrap(lesson.id)
        await waitUntil { model.lessonsQuery.value.count == 1 }

        model.beginNewSession()
        var draft = try XCTUnwrap(model.draft)
        draft.minutes = 30
        draft.linkedLessonID = lessonID
        let saved = try await model.save(draft)

        await waitUntil { model.sessions.count == 1 }
        XCTAssertEqual(saved.lessonId, lessonID)
        XCTAssertNil(saved.songId)
        let session = try XCTUnwrap(model.sessions.first)
        XCTAssertEqual(model.subject(for: session), "Rolls · The Forward Roll")

        // Deleting the lesson clears the link without losing the session.
        try await repository.delete(id: lessonID)
        await waitUntil { model.sessions.first?.lessonId == nil }
        XCTAssertEqual(model.sessions.count, 1)
    }

    func testUnlinkedSessionReadsAsFreePractice() async throws {
        let model = await makeModel()
        model.beginNewSession()
        try await model.save(try XCTUnwrap(model.draft))
        await waitUntil { model.sessions.count == 1 }
        let session = try XCTUnwrap(model.sessions.first)
        XCTAssertEqual(model.subject(for: session), "Free practice")
    }

    // MARK: - Acceptance criterion 2: closing a player logs time

    func testClosingAPlayerSessionLogsPlayedTime() async throws {
        let model = await makeModel()
        let song = try await SongRepository(database: database)
            .add(Song(title: "Cripple Creek", filePath: "test.mid", fileFormat: "mid"))
        let songID = try XCTUnwrap(song.id)

        let clock = ClockBox(start: Date(timeIntervalSince1970: 1_700_000_000))
        let playback = try makePlaybackViewModel(clock: clock)
        var summaries: [PlaybackSessionSummary] = []
        playback.onSessionEnded = { summaries.append($0) }

        await playback.load(track: try midiTrack(songID: songID))
        playback.play()
        clock.advance(by: 90)
        playback.stop()

        XCTAssertEqual(summaries.count, 1, "closing the player logs exactly one session")
        let summary = try XCTUnwrap(summaries.first)
        XCTAssertEqual(summary.elapsed, 90, accuracy: 0.001)
        XCTAssertEqual(summary.track?.id, songID)

        let maybeLog = try await model.logPlayback(summary)
        let logged = try XCTUnwrap(maybeLog)
        XCTAssertEqual(logged.durationSeconds, 90)
        XCTAssertEqual(logged.songId, songID)
        XCTAssertEqual(logged.date, clock.now)

        // …and it shows up in the tab through the observation.
        await waitUntil { model.sessions.count == 1 }
        XCTAssertEqual(model.sessions.first?.durationSeconds, 90)
        let session = try XCTUnwrap(model.sessions.first)
        XCTAssertEqual(model.subject(for: session), "Cripple Creek")
        XCTAssertEqual(PracticeLogViewModel.formattedDuration(seconds: model.totalDurationSeconds), "1 min")
    }

    func testPausedTimeIsNotCounted() async throws {
        let clock = ClockBox(start: Date(timeIntervalSince1970: 1_700_000_000))
        let playback = try makePlaybackViewModel(clock: clock)
        var summaries: [PlaybackSessionSummary] = []
        playback.onSessionEnded = { summaries.append($0) }

        await playback.load(track: try midiTrack(songID: nil))
        playback.play()
        clock.advance(by: 60)
        playback.pause()
        clock.advance(by: 600)                 // ten minutes on the clock, paused
        playback.resume()
        clock.advance(by: 30)
        playback.stop()

        XCTAssertEqual(summaries.count, 1)
        let summary = try XCTUnwrap(summaries.first)
        XCTAssertEqual(summary.elapsed, 90, accuracy: 0.001)
    }

    func testShortPlaybackIsNotLogged() async throws {
        let model = await makeModel()
        let clock = ClockBox(start: Date(timeIntervalSince1970: 1_700_000_000))
        let playback = try makePlaybackViewModel(clock: clock)

        await playback.load(track: try midiTrack(songID: nil))
        playback.play()
        clock.advance(by: 5)
        playback.stop()

        let summary = PlaybackSessionSummary(track: nil, elapsed: 5, endedAt: clock.now)
        let logged = try await model.logPlayback(summary)
        XCTAssertNil(logged, "a five-second stop is not practice time")
        XCTAssertTrue(model.sessions.isEmpty)
    }

    // MARK: - Repository

    func testRepositoryWritesEntriesAndObservesThem() async throws {
        let repository = PractiseRepository(database: database)
        let session = try await repository.addSession(PractiseSession(durationSeconds: 600))
        let sessionID = try XCTUnwrap(session.id)

        let query = ObservableQuery<[PractiseEntry]>([])
        query.start(repository.observeEntries(forSession: sessionID), in: database.dbQueue)
        await waitUntil { query.isLoaded }

        try await repository.addEntry(
            PractiseEntry(sessionId: sessionID, accuracy: 0.75, tempo: 90, durationSeconds: 300))
        await waitUntil { query.value.count == 1 }
        XCTAssertEqual(query.value.first?.sessionId, sessionID)
        let entries = try await repository.entries(forSession: sessionID)
        XCTAssertEqual(entries.count, 1)
        query.stop()
    }

    func testRepositoryTotalsAndDelete() async throws {
        let repository = PractiseRepository(database: database)
        let session = try await repository.addSession(PractiseSession(durationSeconds: 900))
        try await repository.addSession(PractiseSession(durationSeconds: 300))
        try await repository.addEntry(PractiseEntry(sessionId: try XCTUnwrap(session.id)))

        let total = try await repository.totalDurationSeconds()
        let count = try await repository.sessionCount()
        XCTAssertEqual(total, 1_200)
        XCTAssertEqual(count, 2)

        let deleted = try await repository.deleteSession(id: try XCTUnwrap(session.id))
        XCTAssertTrue(deleted)
        let remaining = try await repository.sessionCount()
        XCTAssertEqual(remaining, 1)
        let entries = try await repository.allEntries()
        XCTAssertEqual(entries.count, 0, "entries cascade with their session")
    }

    // MARK: - Unavailable store

    func testModelWithoutADatabaseReportsUnavailable() async throws {
        let offline = PracticeLogViewModel(database: nil)
        defer { offline.stopObserving() }

        XCTAssertFalse(offline.isAvailable)
        XCTAssertEqual(offline.errorMessage, PracticeLogViewModel.storeMessage)
        XCTAssertFalse(offline.isLoading)

        offline.beginNewSession()
        XCTAssertNotNil(offline.draft, "the modal still opens; saving is what fails")

        do {
            _ = try await offline.saveDraft()
            XCTFail("saving without a store must fail")
        } catch let error as PracticeLogViewModelError {
            XCTAssertEqual(error, .storeUnavailable)
        }
        do {
            _ = try await offline.logPlayback(
                PlaybackSessionSummary(track: nil, elapsed: 600, endedAt: Date()))
            XCTFail("logging without a store must fail")
        } catch let error as PracticeLogViewModelError {
            XCTAssertEqual(error, .storeUnavailable)
        }
    }

    func testSaveDraftWithoutADraftFails() async throws {
        let model = await makeModel()
        do {
            _ = try await model.saveDraft()
            XCTFail("nothing to save")
        } catch let error as PracticeLogViewModelError {
            XCTAssertEqual(error, .noDraft)
        }
    }

    // MARK: - Hub wiring

    func testHubUsesThePracticeLogTabModel() async throws {
        let hub = LearningViewModel(database: database)
        defer { hub.stopObserving() }
        await waitUntil { hub.practiceLog.sessionsQuery.isLoaded }

        hub.practiceLog.beginNewSession()
        try await hub.practiceLog.saveDraft()
        await waitUntil { hub.practiceLog.sessions.count == 1 }

        hub.selectTab(.practiceLog)
        XCTAssertEqual(hub.tab, .practiceLog)
        // The view keeps no state of its own; the model drives the list.
        let view = PracticeLogView(model: hub.practiceLog)
        XCTAssertEqual(Mirror(reflecting: view).children.compactMap(\.label), ["model"])
    }

    // MARK: - Helpers

    /// A controllable clock shared with `PlaybackViewModel`.
    private func makePlaybackViewModel(clock: ClockBox) throws -> PlaybackViewModel {
        let model = PlaybackViewModel(documentsDirectory: tempDirectory, now: { clock.now })
        model.loadSoundFont()
        XCTAssertNil(model.errorMessage, "the bundled SoundFont must resolve")
        return model
    }

    /// A track whose file is the minimal one-note MIDI written into the temp
    /// directory (`PlaybackSoundFontTests` uses the same bytes).
    private func midiTrack(songID: Int64?) throws -> Track {
        let midiBytes: [UInt8] = [
            0x4D, 0x54, 0x68, 0x64, 0x00, 0x00, 0x00, 0x06, 0x00, 0x00, 0x00, 0x01, 0x00, 0x60,
            0x4D, 0x54, 0x72, 0x6B, 0x00, 0x00, 0x00, 0x0C, 0x00, 0x90, 0x3C, 0x40, 0x60, 0x80,
            0x3C, 0x40, 0x00, 0xFF, 0x2F, 0x00,
        ]
        let url = tempDirectory.appendingPathComponent("test.mid")
        if !FileManager.default.fileExists(atPath: url.path) {
            try Data(midiBytes).write(to: url)
        }
        return Track(
            id: songID,
            title: "Cripple Creek",
            filePath: "test.mid",
            fileType: .midi)
    }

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

/// A clock the test moves by hand. `PlaybackViewModel` measures played time with
/// it, so session durations are asserted without sleeping.
private final class ClockBox {
    private(set) var now: Date

    init(start: Date) {
        now = start
    }

    func advance(by interval: TimeInterval) {
        now = now.addingTimeInterval(interval)
    }
}
