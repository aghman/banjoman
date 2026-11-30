import Foundation

/// Presentation state for the play-along player (ban-02f.6).
///
/// Owns no audio: everything goes through `PlayAlongService`, and the overlay
/// reads `@Observable` properties that a 120 ms poll refreshes while a run is
/// live. The poll is the only thing that changes the score, so the view stays
/// declarative.
@MainActor
@Observable
final class PlayAlongViewModel {

    // MARK: - Published state

    private(set) var notes: [PlayAlongNote] = []
    private(set) var score = PlayAlongScore.zero
    private(set) var elapsed: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var isRunning = false
    private(set) var isFinished = false
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var fileName: String?

    /// Overall score an attempt needs to pass and mark the exercise complete.
    let passThreshold: Double

    /// Fretboard highlighting the expected notes (ban-3pc.2).
    ///
    /// Owned by the model like everything else here; fed from the same
    /// `notes` the note strip renders, so the lit positions and the scored
    /// sequence cannot disagree. Sync is anchored to `elapsed` — the run's
    /// only timeline.
    let fretboard = FretboardViewModel()

    // MARK: - Private

    private let service: PlayAlongServicing
    private let soundFontURL: URL?
    private var midiFile: URL?
    private var exerciseID: Int64?
    private var lessonID: Int64?
    private var pollTask: Task<Void, Never>?

    convenience init(
        database: AppDatabase? = AppDatabase.live,
        soundFontURL: URL? = PlayAlongViewModel.bundledSoundFontURL(),
        configuration: PlayAlongScoringConfiguration = PlayAlongScoringConfiguration()
    ) {
        let repository = database.map { ProgressRepository(database: $0) }
        self.init(
            service: PlayAlongService(
                progressRepository: repository,
                configuration: configuration),
            soundFontURL: soundFontURL,
            configuration: configuration)
    }

    /// Test seam: any `PlayAlongServicing`, so the poll/finish state machine is
    /// exercised without a microphone or a MIDI player.
    init(
        service: PlayAlongServicing,
        soundFontURL: URL? = nil,
        configuration: PlayAlongScoringConfiguration = PlayAlongScoringConfiguration()
    ) {
        self.service = service
        self.soundFontURL = soundFontURL
        self.passThreshold = configuration.passThreshold
    }

    /// The bundled GeneralUser GS bank, or `nil` when the build has no resources.
    nonisolated static func bundledSoundFontURL() -> URL? {
        Bundle.module.url(forResource: "GeneralUser GS", withExtension: "sf2")
            ?? Bundle.main.url(forResource: "GeneralUser GS", withExtension: "sf2")
    }

    // MARK: - Loading

    /// Reads the expected notes of a `.mid` file. Does not touch audio.
    func load(midiFile url: URL, exerciseID: Int64? = nil, lessonID: Int64? = nil) async {
        stopPolling()
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        self.midiFile = url
        self.fileName = url.lastPathComponent
        self.exerciseID = exerciseID
        self.lessonID = lessonID
        self.score = .zero
        self.isFinished = false

        do {
            notes = try await service.notes(midiFileAt: url)
        } catch {
            notes = []
            errorMessage = error.localizedDescription
        }
        // Fretboard (ban-3pc.2): expected notes -> fretted positions. An empty
        // note list (failure or a noteless file) clears the board. Reset the
        // run clock with the content so a re-load on a long-lived model can
        // never show the previous tune's region (review rev-20261130-082751-
        // 5086, notes): `elapsed` is the play-along's only timeline.
        elapsed = 0
        fretboard.load(expectedNotes: notes)
    }

    // MARK: - Transport

    func start() async {
        guard let midiFile, !notes.isEmpty, !isRunning else { return }
        errorMessage = nil
        isFinished = false
        score = .zero
        elapsed = 0

        do {
            try await service.start(
                midiFileAt: midiFile,
                notes: notes,
                exerciseID: exerciseID,
                lessonID: lessonID,
                soundFontURL: soundFontURL)
            isRunning = true
            startPolling()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Stops the run, scores it and persists the best accuracy.
    ///
    /// The playhead is re-read after `finish()` because the service tears the
    /// player down there: the final `elapsed`/`duration` only survive in its
    /// retained snapshot. `isRunning` is re-asserted after every `await`, so a
    /// poll that was already in flight when the user pressed stop cannot leave
    /// the overlay looking like a live run.
    func stop() async {
        guard isRunning else { return }
        isRunning = false
        stopPolling()
        let final = await service.finish()
        score = final
        applyPlayhead(await service.snapshot())
        isRunning = false
        isFinished = true
        if let message = await service.errorMessage {
            errorMessage = message
        }
    }

    /// Abandons the run without saving a score (closing the sheet).
    func cancel() {
        stopPolling()
        isRunning = false
        Task { await service.cancel() }
    }

    // MARK: - Polling

    private func startPolling() {
        stopPolling()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let snapshot = await self.service.snapshot()
                // `stop()`/`cancel()` can land while `snapshot()` is in flight:
                // the task is cancelled but the already-suspended call still
                // resumes with a snapshot taken before the stop. Applying it
                // would re-set `isRunning` and show the pre-stop score again,
                // so a cancelled poll discards its result instead.
                guard !Task.isCancelled else { return }
                self.apply(snapshot)
                if !snapshot.isPlaying {
                    // Natural end of the MIDI: score and persist it.
                    await self.finishNaturally()
                    return
                }
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func apply(_ snapshot: PlayAlongSnapshot) {
        score = snapshot.score
        applyPlayhead(snapshot)
        if snapshot.isPlaying {
            isRunning = true
        }
    }

    /// Updates the run clock only, never the score or the running flag, so a
    /// snapshot taken after the run ended cannot resurrect it.
    private func applyPlayhead(_ snapshot: PlayAlongSnapshot) {
        if snapshot.isPlaying || snapshot.duration > 0 {
            elapsed = snapshot.elapsed
            duration = snapshot.duration
        }
    }

    private func finishNaturally() async {
        guard isRunning else { return }
        isRunning = false
        let final = await service.finish()
        score = final
        isRunning = false
        isFinished = true
        if let message = await service.errorMessage {
            errorMessage = message
        }
    }
}
