import AVFoundation
import Foundation
import Tuna

/// Live state of a play-along run, polled by the view model.
struct PlayAlongSnapshot: Sendable, Equatable {
    var score: PlayAlongScore
    var elapsed: TimeInterval
    var duration: TimeInterval
    var isPlaying: Bool
}

enum PlayAlongError: LocalizedError, Equatable {
    case microphoneDenied
    case playbackUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .microphoneDenied:
            return "Microphone access denied. Enable in System Settings → Privacy → Microphone."
        case .playbackUnavailable(let reason):
            return "Play-along playback unavailable: \(reason)"
        }
    }
}

/// What `PlayAlongViewModel` needs from the audio service, so the poll/finish
/// state machine can be tested without a microphone or a MIDI player.
protocol PlayAlongServicing: Sendable {
    func notes(midiFileAt url: URL) async throws -> [PlayAlongNote]
    func start(
        midiFileAt url: URL,
        notes: [PlayAlongNote]?,
        exerciseID: Int64?,
        lessonID: Int64?,
        soundFontURL: URL?) async throws
    func snapshot() async -> PlayAlongSnapshot
    func finish() async -> PlayAlongScore
    func cancel() async
    var errorMessage: String? { get async }
}

/// Forwards Tuna pitch callbacks into the scoring session.
///
/// `PitchEngineDelegate` is a class-bound, non-Sendable protocol and callbacks
/// arrive on Tuna's own queue, so this tiny box is the only shared mutable-free
/// object between the audio graph and the actor.
private final class PlayAlongPitchBridge: PitchEngineDelegate, @unchecked Sendable {
    private let onFrequency: @Sendable (Double) -> Void

    init(onFrequency: @escaping @Sendable (Double) -> Void) {
        self.onFrequency = onFrequency
    }

    nonisolated func pitchEngine(
        _ pitchEngine: PitchEngine,
        didReceive result: Result<Tuna.Pitch, Error>
    ) {
        guard case .success(let pitch) = result else { return }
        onFrequency(pitch.frequency)
    }
}

/// Play-along scoring service (ban-02f.6).
///
/// Plays the expected MIDI through `AVMIDIPlayer`, listens to the instrument
/// through the same Tuna YIN engine the tuner uses, and feeds the readings into
/// a `PlayAlongSession`. On finish the attempt is scored and the best accuracy
/// is merged into `user_progress` for the exercise (or lesson).
///
/// All audio handles stay inside this actor; the UI sees `PlayAlongSnapshot`
/// values only.
actor PlayAlongService: PlayAlongServicing {

    private let progressRepository: ProgressRepository?
    private let configuration: PlayAlongScoringConfiguration
    private let clock: @Sendable () -> Date

    private var pitchEngine: PitchEngine?
    private var bridge: PlayAlongPitchBridge?
    private var midiPlayer: AVMIDIPlayer?
    private var session: PlayAlongSession?

    private var exerciseID: Int64?
    private var lessonID: Int64?
    private var isRunning = false
    private var didFinish = false
    private var lastScore = PlayAlongScore.zero
    private var lastError: String?
    /// Playhead values of the last snapshot, kept so the UI still shows the
    /// finished run after the player is torn down.
    private var lastElapsed: TimeInterval = 0
    private var lastDuration: TimeInterval = 0

    init(
        progressRepository: ProgressRepository? = nil,
        configuration: PlayAlongScoringConfiguration = PlayAlongScoringConfiguration(),
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.progressRepository = progressRepository
        self.configuration = configuration
        self.clock = clock
    }

    // MARK: - Notes

    /// Expected notes of a MIDI file, for display before the run starts.
    func notes(midiFileAt url: URL) async throws -> [PlayAlongNote] {
        try PlayAlongMIDI.notes(fileAt: url)
    }

    // MARK: - Transport

    /// Starts playback and microphone scoring for one attempt.
    ///
    /// - Parameter notes: the expected sequence. Omit to read it from the MIDI
    ///   file itself; passing it lets the caller use a tab-derived sequence that
    ///   is independent of the backing track.
    func start(
        midiFileAt url: URL,
        notes: [PlayAlongNote]? = nil,
        exerciseID: Int64? = nil,
        lessonID: Int64? = nil,
        soundFontURL: URL? = nil
    ) async throws {
        stopAudio()

        let expected = try notes ?? PlayAlongMIDI.notes(fileAt: url)
        guard !expected.isEmpty else {
            throw PlayAlongMIDIError.noNotes(name: url.lastPathComponent)
        }

        let player: AVMIDIPlayer
        do {
            player = try AVMIDIPlayer(contentsOf: url, soundBankURL: soundFontURL)
        } catch {
            throw PlayAlongError.playbackUnavailable(error.localizedDescription)
        }

        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else { throw PlayAlongError.microphoneDenied }

        let session = PlayAlongSession(
            notes: expected,
            configuration: configuration,
            startedAt: clock(),
            clock: clock)
        self.session = session
        self.exerciseID = exerciseID
        self.lessonID = lessonID
        self.lastScore = .zero
        self.lastError = nil
        self.didFinish = false

        let engine = PitchEngine(bufferSize: 2048, estimationStrategy: .yin)
        let bridge = PlayAlongPitchBridge { frequency in
            Task { await session.record(frequency: frequency) }
        }
        engine.delegate = bridge
        self.pitchEngine = engine
        self.bridge = bridge
        engine.start()

        player.currentPosition = 0
        player.prepareToPlay()
        self.midiPlayer = player
        self.lastElapsed = 0
        self.lastDuration = player.duration
        isRunning = true
        player.play { [weak self] in
            Task { await self?.handlePlaybackCompleted() }
        }
    }

    /// Stops playback and the microphone, scores the run, persists the result
    /// and returns the final score. Safe to call more than once.
    @discardableResult
    func finish() async -> PlayAlongScore {
        guard let session else { return lastScore }
        if let player = midiPlayer {
            lastElapsed = player.currentPosition
            lastDuration = player.duration
        }
        stopAudio()
        let score = await session.finish()
        lastScore = score

        if !didFinish {
            didFinish = true
            await persist(score)
        }
        self.session = nil
        return score
    }

    /// Abandons the run without scoring or persisting it.
    func cancel() async {
        stopAudio()
        session = nil
        lastScore = .zero
        lastElapsed = 0
        lastDuration = 0
    }

    /// Live score, playhead and state for the overlay. Safe to poll.
    func snapshot() async -> PlayAlongSnapshot {
        let score = await session?.currentScore() ?? lastScore
        let duration = midiPlayer?.duration ?? lastDuration
        let elapsed = midiPlayer?.currentPosition ?? lastElapsed
        return PlayAlongSnapshot(
            score: score,
            elapsed: elapsed,
            duration: duration,
            isPlaying: isRunning)
    }

    /// Non-fatal persistence error from the last finish, if any.
    var errorMessage: String? { lastError }

    // MARK: - Playback end

    private func handlePlaybackCompleted() async {
        guard isRunning else { return }   // a manual stop also fires completion
        await finish()
    }

    // MARK: - Persistence

    private func persist(_ score: PlayAlongScore) async {
        await store(score, exerciseID: exerciseID, lessonID: lessonID)
    }

    /// Merges an attempt into `user_progress` (best accuracy only ever grows).
    /// Split out from `finish` so persistence can be exercised without audio.
    func store(_ score: PlayAlongScore, exerciseID: Int64?, lessonID: Int64?) async {
        guard exerciseID != nil || lessonID != nil,
              let progressRepository else { return }
        do {
            try await progressRepository.recordResult(
                exerciseId: exerciseID,
                lessonId: lessonID,
                accuracy: score.overall,
                completed: score.isPassing(threshold: configuration.passThreshold))
        } catch {
            lastError = "Could not save this attempt: \(error.localizedDescription)"
        }
    }

    // MARK: - Teardown

    private func stopAudio() {
        pitchEngine?.stop()
        pitchEngine = nil
        bridge = nil
        midiPlayer?.stop()
        midiPlayer = nil
        isRunning = false
    }
}
