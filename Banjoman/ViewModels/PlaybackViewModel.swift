import Foundation
import AVFoundation

/// Manages MIDI/audio playback for a selected track with play/pause/stop and tempo control.
/// Uses AVMIDIPlayer + bundled GeneralUser GS SoundFont.
@MainActor
@Observable
final class PlaybackViewModel {

    // MARK: - Published state

    private(set) var state: PlaybackState = .idle
    private(set) var tempo: Double = 1.0           // 0.5…2.0× rate
    private(set) var currentTrack: Track?
    private(set) var errorMessage: String?
    /// Length of the loaded file in seconds (0 when nothing is loaded). Filled
    /// from `AVMIDIPlayer.duration` on load, so it matches what will play.
    private(set) var duration: TimeInterval = 0

    /// Called when a playback session ends — stop, a new load, natural end —
    /// with the time actually spent playing. The app wires this to the practice
    /// log (ban-02f.4). Not observed state: it is a side-channel, not UI.
    @ObservationIgnored var onSessionEnded: ((PlaybackSessionSummary) -> Void)?

    // MARK: - Private

    private let documentsDirectory: URL
    /// Clock used to measure played time; tests inject a controllable one.
    private let now: () -> Date
    /// When the current run of playback started; nil while paused/idle.
    private var sessionStartedAt: Date?
    /// Played seconds accumulated in the current session across pauses.
    private var sessionElapsed: TimeInterval = 0
    /// Track the current session belongs to.
    private var sessionTrack: Track?
    private var midiPlayer: AVMIDIPlayer?
    private var soundFontURL: URL?
    private var progressTimer: Timer?
    private var loopStart: TimeInterval?
    private var loopEnd: TimeInterval?

    // MARK: - Lifecycle

    /// - Parameter documentsDirectory: root for relative `Track.filePath`s;
    ///   defaults to the app sandbox's Documents. Tests pass a temp directory.
    /// - Parameter now: clock for measuring played time. Tests inject a
    ///   controllable clock so a session's duration can be asserted without
    ///   waiting.
    init(documentsDirectory: URL? = nil, now: @escaping () -> Date = Date.init) {
        self.documentsDirectory = documentsDirectory
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.now = now
    }

    /// Must be called once after init to locate the SoundFont.
    func loadSoundFont() {
        let sfURL = Bundle.module.url(forResource: "GeneralUser GS", withExtension: "sf2")
            ?? Bundle.main.url(forResource: "GeneralUser GS", withExtension: "sf2")
        guard let sfURL else {
            errorMessage = "SoundFont not found in bundle."
            return
        }
        soundFontURL = sfURL
    }

    // MARK: - Load & Play

    func load(track: Track) async {
        stop()

        let fileURL = resolveURL(for: track)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            errorMessage = "File not found: \(track.filePath)"
            return
        }

        do {
            let player = try AVMIDIPlayer(contentsOf: fileURL, soundBankURL: soundFontURL)
            player.currentPosition = 0
            player.rate = Float(tempo)
            player.prepareToPlay()
            midiPlayer = player
            currentTrack = track
            // The file's own timeline — ban-9af.2 requires the player to report
            // the imported duration, and this is the value playback runs on.
            duration = player.duration
            state = .stopped
            errorMessage = nil
        } catch {
            duration = 0
            errorMessage = "Failed to load track: \(error.localizedDescription)"
        }
    }

    func play() {
        guard let player = midiPlayer else {
            errorMessage = "No track loaded."
            return
        }
        player.play {
            // Completion — playback ended naturally; the session is over.
            Task { @MainActor in
                self.endPlaybackSession()
                self.state = .stopped
            }
        }
        startProgressTimer()
        beginPlaybackSegment()
        state = .playing(
            currentPosition: player.currentPosition,
            duration: player.duration
        )
    }

    func pause() {
        guard let player = midiPlayer else { return }
        player.stop()
        stopProgressTimer()
        finishPlaybackSegment()
        state = .paused(
            currentPosition: player.currentPosition,
            duration: player.duration
        )
    }

    func resume() {
        guard case .paused = state, let player = midiPlayer else { return }
        player.currentPosition = player.currentPosition
        player.play {
            Task { @MainActor in
                self.endPlaybackSession()
                self.state = .stopped
            }
        }
        startProgressTimer()
        beginPlaybackSegment()
        state = .playing(
            currentPosition: player.currentPosition,
            duration: player.duration
        )
    }

    func stop() {
        // Closing the player ends the practice session first: `currentTrack` is
        // cleared below, and the practice log needs it (ban-02f.4).
        endPlaybackSession()
        midiPlayer?.stop()
        stopProgressTimer()
        midiPlayer = nil
        currentTrack = nil
        duration = 0
        state = .idle
    }

    func togglePlayPause() {
        switch state {
        case .idle, .stopped:
            play()
        case .playing:
            pause()
        case .paused:
            resume()
        }
    }

    // MARK: - Tempo

    func setTempo(_ rate: Double) {
        let clamped = max(0.5, min(2.0, rate))
        tempo = clamped
        midiPlayer?.rate = Float(clamped)
    }

    // MARK: - Loop

    func setLoopRange(start: TimeInterval, end: TimeInterval) {
        loopStart = start
        loopEnd = end
    }

    func clearLoop() {
        loopStart = nil
        loopEnd = nil
    }

    // MARK: - Seek

    func seek(to position: TimeInterval) {
        guard let player = midiPlayer else { return }
        let clamped = max(0, min(position, player.duration))
        player.currentPosition = clamped
    }

    // MARK: - Practice session timing (ban-02f.4)

    /// Starts (or restarts after a pause) measuring played time.
    private func beginPlaybackSegment() {
        sessionStartedAt = now()
        if sessionTrack == nil {
            sessionTrack = currentTrack
        }
    }

    /// Adds the current run's played time to the session total.
    private func finishPlaybackSegment(at date: Date? = nil) {
        guard let startedAt = sessionStartedAt else { return }
        let endedAt = date ?? now()
        sessionElapsed += max(0, endedAt.timeIntervalSince(startedAt))
        sessionStartedAt = nil
    }

    /// Ends the session and hands its played time to `onSessionEnded`.
    ///
    /// Idempotent: with no time played (never started, or already ended) it
    /// emits nothing, so stop-then-load and a natural end followed by `stop()`
    /// log one session, not two.
    private func endPlaybackSession() {
        let endedAt = now()
        finishPlaybackSegment(at: endedAt)
        let elapsed = sessionElapsed
        let track = sessionTrack
        sessionElapsed = 0
        sessionTrack = nil
        guard elapsed > 0 else { return }
        onSessionEnded?(PlaybackSessionSummary(track: track, elapsed: elapsed, endedAt: endedAt))
    }

    // MARK: - Private

    private func startProgressTimer() {
        stopProgressTimer()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tickProgress()
            }
        }
    }

    private func stopProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = nil
    }

    private func tickProgress() {
        guard let player = midiPlayer, case .playing = state else { return }
        let pos = player.currentPosition
        let dur = player.duration

        // Loop check
        if let end = loopEnd, pos >= end {
            let start = loopStart ?? 0
            player.currentPosition = start
        }

        state = .playing(currentPosition: pos, duration: dur)
    }

    private func resolveURL(for track: Track) -> URL {
        documentsDirectory.appendingPathComponent(track.filePath)
    }
}

/// One finished playback session, handed to the practice log when the player
/// closes (ban-02f.4).
struct PlaybackSessionSummary: Equatable {
    /// Track that was playing; its `id` links the logged session to the song.
    /// Nil when nothing was loaded.
    var track: Track?
    /// Seconds actually spent playing — paused time is excluded.
    var elapsed: TimeInterval
    /// When the session ended.
    var endedAt: Date
}