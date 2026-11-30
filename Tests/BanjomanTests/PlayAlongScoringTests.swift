import XCTest
import GRDB
@testable import Banjoman

/// Play-along scoring suite for ban-02f.6.
///
/// The acceptance criteria are behavioural: a correctly played note sequence
/// must score above 80%, and silence must score near zero. The scorer is pure,
/// so these tests feed it synthetic pitch readings instead of a microphone; the
/// session test drives the actor with a hand-moved clock, and the persistence
/// test uses the real repository against an in-memory GRDB store.
final class PlayAlongScoringTests: XCTestCase {

    // MARK: - Fixtures

    /// A stepwise line of `count` notes, one every `spacing` seconds.
    private func line(
        startingAt midi: Int = 60,
        count: Int = 8,
        spacing: TimeInterval = 0.5,
        duration: TimeInterval = 0.25
    ) -> [PlayAlongNote] {
        (0..<count).map {
            PlayAlongNote(midiNote: midi + $0, start: Double($0) * spacing, duration: duration)
        }
    }

    /// Frequency of `midi`, optionally detuned by `cents`.
    private func frequency(_ midi: Int, cents: Double = 0) -> Double {
        PlayAlongNote.frequency(forMIDINote: midi) * pow(2, cents / 1200)
    }

    /// Readings that play `notes` exactly on time and in tune.
    private func readings(
        for notes: [PlayAlongNote],
        cents: Double = 0,
        offset: TimeInterval = 0
    ) -> [PlayAlongObservation] {
        notes.map {
            PlayAlongObservation(
                time: $0.start + offset,
                frequency: frequency($0.midiNote, cents: cents))
        }
    }

    // MARK: - Acceptance criterion 1: a correct sequence scores > 80%

    func testCorrectSequenceScoresAbovePassThreshold() {
        let notes = line()
        let score = PlayAlongScorer.score(
            expected: notes,
            observations: readings(for: notes))

        XCTAssertEqual(score.totalNotes, 8)
        XCTAssertEqual(score.matchedNotes, 8)
        XCTAssertEqual(score.noteAccuracy, 1, accuracy: 0.0001)
        XCTAssertEqual(score.timingAccuracy, 1, accuracy: 0.0001)
        XCTAssertEqual(score.overall, 1, accuracy: 0.0001)
        XCTAssertGreaterThan(score.overall, 0.8, "a correct run must pass")
        XCTAssertTrue(score.isPassing())
        XCTAssertFalse(score.isEmpty)
    }

    func testCorrectSequenceSlightlyOutOfTuneStillScoresAbovePassThreshold() {
        // A real instrument is never perfectly at A4 = 440: ±20¢ is "in tune".
        let notes = line(startingAt: 55, count: 12)
        for cents in [-20.0, 20.0] {
            let score = PlayAlongScorer.score(
                expected: notes,
                observations: readings(for: notes, cents: cents))
            XCTAssertEqual(score.noteAccuracy, 1, accuracy: 0.0001, "±\(cents)¢ is the same note")
            XCTAssertGreaterThan(score.overall, 0.8)
        }
    }

    // MARK: - Acceptance criterion 2: silence scores near 0

    func testSilenceScoresZero() {
        let score = PlayAlongScorer.score(expected: line(), observations: [])

        XCTAssertEqual(score.matchedNotes, 0)
        XCTAssertEqual(score.noteAccuracy, 0)
        XCTAssertEqual(score.timingAccuracy, 0)
        XCTAssertEqual(score.overall, 0)
        XCTAssertTrue(score.isEmpty)
        XCTAssertFalse(score.isPassing())
    }

    func testEmptyExpectedSequenceScoresZero() {
        let score = PlayAlongScorer.score(
            expected: [],
            observations: [PlayAlongObservation(time: 0, frequency: 440)])
        XCTAssertEqual(score, .zero)
    }

    // MARK: - Wrong notes and stray readings

    func testWrongNotesDoNotCount() {
        let notes = line(count: 4)
        // Same rhythm, a fifth below throughout.
        let observations = notes.map {
            PlayAlongObservation(time: $0.start, frequency: frequency($0.midiNote - 7))
        }
        let score = PlayAlongScorer.score(expected: notes, observations: observations)

        XCTAssertEqual(score.matchedNotes, 0)
        XCTAssertEqual(score.overall, 0)
    }

    func testAnOctaveErrorIsNotTheRightNote() {
        let notes = [PlayAlongNote(midiNote: 60, start: 0)]
        let score = PlayAlongScorer.score(
            expected: notes,
            observations: [PlayAlongObservation(time: 0, frequency: frequency(72))])
        XCTAssertEqual(score.noteAccuracy, 0)
    }

    func testObservationsOutsideTheNoteWindowAreIgnored() {
        let notes = [PlayAlongNote(midiNote: 60, start: 0, duration: 0.25)]
        // Default late edge: 0.25 + 0.18 = 0.43 s.
        let tooLate = PlayAlongObservation(time: 0.6, frequency: frequency(60))
        let score = PlayAlongScorer.score(expected: notes, observations: [tooLate])
        XCTAssertEqual(score.matchedNotes, 0)

        let justLate = PlayAlongObservation(time: 0.4, frequency: frequency(60))
        XCTAssertEqual(
            PlayAlongScorer.score(expected: notes, observations: [justLate]).matchedNotes, 1)
    }

    func testOneHeldPitchDoesNotCoverARepeatedRoll() {
        let notes = (0..<4).map {
            PlayAlongNote(midiNote: 67, start: Double($0) * 0.25, duration: 0.2)
        }
        let held = [PlayAlongObservation(time: 0, frequency: frequency(67))]
        let score = PlayAlongScorer.score(expected: notes, observations: held)

        XCTAssertEqual(score.matchedNotes, 1, "one reading satisfies one note slot only")
        XCTAssertEqual(score.noteAccuracy, 0.25, accuracy: 0.0001)
        XCTAssertLessThan(score.overall, 0.8)
    }

    func testExtraReadingsDoNotInflateTheScore() {
        let notes = line(count: 2)
        var observations = readings(for: notes)
        observations.append(PlayAlongObservation(time: 0.01, frequency: frequency(61)))
        observations.append(PlayAlongObservation(time: 0.02, frequency: frequency(62)))
        let score = PlayAlongScorer.score(expected: notes, observations: observations)

        XCTAssertEqual(score.matchedNotes, 2)
        XCTAssertEqual(score.noteAccuracy, 1, accuracy: 0.0001)
        XCTAssertEqual(score.totalNotes, 2)
    }

    // MARK: - Timing

    func testLateNotesKeepAccuracyButLoseTimingCredit() {
        let notes = line()
        let score = PlayAlongScorer.score(
            expected: notes,
            observations: readings(for: notes, offset: 0.1))

        XCTAssertEqual(score.noteAccuracy, 1, accuracy: 0.0001)
        XCTAssertEqual(score.timingAccuracy, 0.6, accuracy: 0.0001)  // 1 − 0.1/0.25
        XCTAssertEqual(score.overall, 0.88, accuracy: 0.0001)
        XCTAssertGreaterThan(score.overall, 0.8)
    }

    func testHalfTheNotesMissedDropsBelowPass() {
        let notes = line(count: 8)
        let score = PlayAlongScorer.score(
            expected: notes,
            observations: readings(for: Array(notes.prefix(4))))

        XCTAssertEqual(score.matchedNotes, 4)
        XCTAssertEqual(score.noteAccuracy, 0.5, accuracy: 0.0001)
        // 0.7 × 0.5 accuracy + 0.3 × 1.0 timing.
        XCTAssertEqual(score.overall, 0.65, accuracy: 0.0001)
        XCTAssertFalse(score.isPassing())
    }

    // MARK: - Session

    func testSessionScoresWithInjectedClock() async {
        let notes = line(count: 4)
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let clock = PlayAlongTestClock(start: start)
        let session = PlayAlongSession(
            notes: notes,
            startedAt: start,
            clock: { clock.now })

        for (index, note) in notes.enumerated() {
            clock.set(start.addingTimeInterval(note.start))
            await session.record(frequency: frequency(note.midiNote))
            if index == 0 {
                let running = await session.currentScore()
                XCTAssertEqual(running.matchedNotes, 1, "live score updates during the run")
            }
        }

        let count = await session.observationCount
        XCTAssertEqual(count, 4)
        let score = await session.finish()
        XCTAssertEqual(score.noteAccuracy, 1, accuracy: 0.0001)
        XCTAssertGreaterThan(score.overall, 0.8)
    }

    func testSessionWithoutReadingsScoresZero() async {
        let session = PlayAlongSession(notes: line())
        let score = await session.finish()
        XCTAssertEqual(score.matchedNotes, 0)
        XCTAssertEqual(score.overall, 0)
        XCTAssertEqual(score.totalNotes, 8, "the expected notes are still counted")
        XCTAssertFalse(score.isPassing())
    }

    // MARK: - Persistence

    func testBestAccuracyIsPersistedPerExercise() async throws {
        let database = try AppDatabase.inMemory()
        let lessons = LessonRepository(database: database)
        let lesson = try await lessons.add(
            Lesson(title: "The Forward Roll", module: "rolls", sortOrder: 1))
        let exercise = try await lessons.addExercise(
            Exercise(lessonId: try XCTUnwrap(lesson.id), title: "Roll drill", sortOrder: 1))
        let exerciseID = try XCTUnwrap(exercise.id)

        let service = PlayAlongService(
            progressRepository: ProgressRepository(database: database))
        let notes = line()

        // A weak attempt, then a passing one.
        let weak = PlayAlongScorer.score(
            expected: notes,
            observations: readings(for: Array(notes.prefix(3))))
        await service.store(weak, exerciseID: exerciseID, lessonID: lesson.id)

        let repository = ProgressRepository(database: database)
        let firstStored = try await repository.progress(forExercise: exerciseID)
        var stored = try XCTUnwrap(firstStored)
        XCTAssertEqual(stored.bestAccuracy ?? 0, weak.overall, accuracy: 0.0001)
        XCTAssertFalse(stored.completed)

        let strong = PlayAlongScorer.score(expected: notes, observations: readings(for: notes))
        await service.store(strong, exerciseID: exerciseID, lessonID: lesson.id)

        let secondStored = try await repository.progress(forExercise: exerciseID)
        stored = try XCTUnwrap(secondStored)
        XCTAssertEqual(stored.bestAccuracy ?? 0, strong.overall, accuracy: 0.0001)
        XCTAssertTrue(stored.completed, "a passing attempt completes the exercise")
        XCTAssertNotNil(stored.completedAt)
        let lessonRows = try await repository.progress(forLesson: try XCTUnwrap(lesson.id))
        XCTAssertEqual(lessonRows.count, 1, "merged, not appended")
    }

    func testSilentAttemptIsPersistedWithoutCompleting() async throws {
        let database = try AppDatabase.inMemory()
        let lessons = LessonRepository(database: database)
        let lesson = try await lessons.add(
            Lesson(title: "Down-Up Thumb", module: "rudiments", sortOrder: 1))
        let exercise = try await lessons.addExercise(
            Exercise(lessonId: try XCTUnwrap(lesson.id), title: "Thumb drill", sortOrder: 1))
        let exerciseID = try XCTUnwrap(exercise.id)

        let service = PlayAlongService(
            progressRepository: ProgressRepository(database: database))
        await service.store(.zero, exerciseID: exerciseID, lessonID: nil)

        let repository = ProgressRepository(database: database)
        let fetched = try await repository.progress(forExercise: exerciseID)
        let stored = try XCTUnwrap(fetched)
        XCTAssertEqual(stored.bestAccuracy ?? 0, 0, accuracy: 0.0001)
        XCTAssertFalse(stored.completed)
    }

    // MARK: - View model

    @MainActor
    func testViewModelPollsLiveScoreAndFinishesWhenPlaybackEnds() async throws {
        let notes = line()
        let midway = PlayAlongScore(
            totalNotes: 8, matchedNotes: 4, noteAccuracy: 0.5, timingAccuracy: 1, overall: 0.65)
        let final = PlayAlongScore(
            totalNotes: 8, matchedNotes: 8, noteAccuracy: 1, timingAccuracy: 1, overall: 1)
        let fake = FakePlayAlongService(notes: notes, snapshots: [
            PlayAlongSnapshot(score: .zero, elapsed: 0, duration: 4, isPlaying: true),
            PlayAlongSnapshot(score: midway, elapsed: 2, duration: 4, isPlaying: true),
            PlayAlongSnapshot(score: midway, elapsed: 4, duration: 4, isPlaying: false),
        ], finalScore: final)

        let model = PlayAlongViewModel(service: fake)
        await model.load(midiFile: URL(fileURLWithPath: "/tmp/roll.mid"), lessonID: 7)
        XCTAssertEqual(model.notes.count, 8)
        XCTAssertFalse(model.isFinished)

        await model.start()
        XCTAssertTrue(model.isRunning)
        let finished = await waitUntil { model.isFinished }
        XCTAssertTrue(finished, "the poll must notice the natural end")

        XCTAssertFalse(model.isRunning)
        XCTAssertEqual(model.score.overall, 1, accuracy: 0.0001)
        XCTAssertEqual(model.elapsed, 4, accuracy: 0.001, "the finished run keeps its playhead")
        XCTAssertEqual(model.duration, 4, accuracy: 0.001)
        let finishCount = await fake.finishCount
        XCTAssertEqual(finishCount, 1, "one attempt is scored once")
    }

    @MainActor
    func testViewModelStopScoresAndPersistsTheAttempt() async throws {
        let notes = line()
        let final = PlayAlongScore(
            totalNotes: 8, matchedNotes: 6, noteAccuracy: 0.75, timingAccuracy: 1, overall: 0.825)
        let fake = FakePlayAlongService(
            notes: notes,
            snapshots: [PlayAlongSnapshot(score: .zero, elapsed: 1.5, duration: 4, isPlaying: true)],
            finalScore: final)

        let model = PlayAlongViewModel(service: fake)
        await model.load(midiFile: URL(fileURLWithPath: "/tmp/roll.mid"), lessonID: 9)
        await model.start()
        await model.stop()

        XCTAssertFalse(model.isRunning)
        XCTAssertTrue(model.isFinished)
        XCTAssertEqual(model.score.overall, 0.825, accuracy: 0.0001)
        let finishCount = await fake.finishCount
        let startCount = await fake.startCount
        XCTAssertEqual(finishCount, 1)
        XCTAssertEqual(startCount, 1)
        let lessonID = await fake.lastLessonID
        XCTAssertEqual(lessonID, 9, "the attempt is recorded against the open lesson")
    }

    @MainActor
    func testViewModelReportsStartFailuresAndStaysIdle() async throws {
        let fake = FakePlayAlongService(
            notes: line(),
            startError: PlayAlongError.microphoneDenied)
        let model = PlayAlongViewModel(service: fake)

        await model.load(midiFile: URL(fileURLWithPath: "/tmp/roll.mid"))
        await model.start()

        XCTAssertFalse(model.isRunning)
        XCTAssertEqual(model.errorMessage, PlayAlongError.microphoneDenied.errorDescription)
    }

    @MainActor
    func testViewModelReportsUnreadableFiles() async throws {
        let fake = FakePlayAlongService(
            notesError: PlayAlongMIDIError.noNotes(name: "empty.mid"))
        let model = PlayAlongViewModel(service: fake)

        await model.load(midiFile: URL(fileURLWithPath: "/tmp/empty.mid"))

        XCTAssertTrue(model.notes.isEmpty)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertFalse(model.isLoading)
        await model.start()
        XCTAssertFalse(model.isRunning, "nothing to play along with")
    }

    @MainActor
    func testClosingTheSheetCancelsTheRun() async throws {
        let fake = FakePlayAlongService(
            notes: line(),
            snapshots: [PlayAlongSnapshot(score: .zero, elapsed: 0, duration: 4, isPlaying: true)])
        let model = PlayAlongViewModel(service: fake)
        await model.load(midiFile: URL(fileURLWithPath: "/tmp/roll.mid"))
        await model.start()

        model.cancel()
        XCTAssertFalse(model.isRunning)

        var cancelled = false
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            if await fake.cancelCount == 1 {
                cancelled = true
                break
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertTrue(cancelled, "dismissing the sheet tears the audio service down")
    }

    @MainActor
    private func waitUntil(
        timeout: TimeInterval = 3,
        _ condition: @MainActor () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline { return false }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        return true
    }

    // MARK: - Sheet wiring

    @MainActor
    func testHubModelOwnsPlayAlongPresentationState() async throws {
        let database = try AppDatabase.inMemory()
        let hub = LearningViewModel(database: database)
        defer { hub.stopObserving() }

        XCTAssertFalse(hub.isChoosingPlayAlongFile)
        XCTAssertFalse(hub.isPresentingPlayAlong)

        hub.choosePlayAlongFile(for: 42)
        XCTAssertTrue(hub.isChoosingPlayAlongFile, "the lesson detail view keeps no @State of its own")
        XCTAssertEqual(hub.playAlongLessonID, 42)

        let file = URL(fileURLWithPath: "/tmp/roll.mid")
        hub.openPlayAlong(fileURL: file)
        XCTAssertFalse(hub.isChoosingPlayAlongFile)
        XCTAssertTrue(hub.isPresentingPlayAlong)
        XCTAssertEqual(hub.playAlongFile, file)

        hub.closePlayAlong()
        XCTAssertFalse(hub.isPresentingPlayAlong)
        XCTAssertNil(hub.playAlongFile)
        XCTAssertNil(hub.playAlongLessonID)
    }

    // MARK: - MIDI reading

    /// The minimal one-note file used across the playback suites: one C4 (60),
    /// a quarter note at the default 120 bpm, so 0.5 s long.
    func testMIDINotesAreReadWithTheFileTempoMap() throws {
        let midiBytes: [UInt8] = [
            0x4D, 0x54, 0x68, 0x64, 0x00, 0x00, 0x00, 0x06, 0x00, 0x00, 0x00, 0x01, 0x00, 0x60,
            0x4D, 0x54, 0x72, 0x6B, 0x00, 0x00, 0x00, 0x0C, 0x00, 0x90, 0x3C, 0x40, 0x60, 0x80,
            0x3C, 0x40, 0x00, 0xFF, 0x2F, 0x00,
        ]
        let notes = try PlayAlongMIDI.notes(data: Data(midiBytes), name: "test.mid")

        XCTAssertEqual(notes.count, 1)
        let note = try XCTUnwrap(notes.first)
        XCTAssertEqual(note.midiNote, 60)
        XCTAssertEqual(note.start, 0, accuracy: 0.001)
        XCTAssertEqual(note.duration, 0.5, accuracy: 0.001)
    }

    func testUnreadableMIDIReportsAReadableError() {
        let garbage = Data([0x00, 0x01, 0x02, 0x03])
        XCTAssertThrowsError(try PlayAlongMIDI.notes(data: garbage, name: "broken.mid")) { error in
            guard case PlayAlongMIDIError.unreadable(let name, _) = error else {
                return XCTFail("expected .unreadable, got \(error)")
            }
            XCTAssertEqual(name, "broken.mid")
        }
    }
}

/// A clock the test moves by hand so session timestamps need no sleeping.
private final class PlayAlongTestClock: @unchecked Sendable {
    private(set) var now: Date

    init(start: Date) {
        now = start
    }

    func set(_ date: Date) {
        now = date
    }
}

/// Test double for the audio service: plays back canned snapshots so the view
/// model's poll/finish loop can be exercised without a microphone.
private actor FakePlayAlongService: PlayAlongServicing {
    private let noteValues: [PlayAlongNote]
    private let notesError: Error?
    private var snapshots: [PlayAlongSnapshot]
    private let finalScore: PlayAlongScore
    private let startError: Error?

    private(set) var startCount = 0
    private(set) var finishCount = 0
    private(set) var cancelCount = 0
    private(set) var lastLessonID: Int64?
    private(set) var lastExerciseID: Int64?

    init(
        notes: [PlayAlongNote] = [],
        notesError: Error? = nil,
        snapshots: [PlayAlongSnapshot] = [],
        finalScore: PlayAlongScore = .zero,
        startError: Error? = nil
    ) {
        self.noteValues = notes
        self.notesError = notesError
        self.snapshots = snapshots
        self.finalScore = finalScore
        self.startError = startError
    }

    func notes(midiFileAt url: URL) async throws -> [PlayAlongNote] {
        if let notesError { throw notesError }
        return noteValues
    }

    func start(
        midiFileAt url: URL,
        notes: [PlayAlongNote]?,
        exerciseID: Int64?,
        lessonID: Int64?,
        soundFontURL: URL?
    ) async throws {
        startCount += 1
        lastExerciseID = exerciseID
        lastLessonID = lessonID
        if let startError { throw startError }
    }

    func snapshot() async -> PlayAlongSnapshot {
        if snapshots.count > 1 {
            return snapshots.removeFirst()
        }
        return snapshots.first
            ?? PlayAlongSnapshot(score: .zero, elapsed: 0, duration: 0, isPlaying: false)
    }

    func finish() async -> PlayAlongScore {
        finishCount += 1
        return finalScore
    }

    func cancel() async {
        cancelCount += 1
    }

    var errorMessage: String? { nil }
}
