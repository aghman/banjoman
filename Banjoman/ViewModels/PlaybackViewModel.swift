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
    /// Library-side notice for selections the player cannot render yet, e.g. a
    /// `.gp5` row while tab preview is unbuilt (ban-9af.7 review
    /// rev-20261130-025212-2116, MINOR). Rendered muted, unlike `errorMessage`,
    /// which is a real failure. Cleared by `stop()` and by a successful load.
    private(set) var previewNotice: String?
    /// How many times the full player view has actually appeared
    /// (`TrackPlayerView.onAppear`). Presentation is otherwise invisible to the
    /// model, which is exactly how the inert `navigationDestination` shipped
    /// green past the view tests (review rev-20261130-025212-2116, MAJOR); this
    /// counter lets a hosted-view test assert the destination really pushed.
    private(set) var playerViewAppearances = 0
    /// Length of the loaded file in seconds (0 when nothing is loaded). Filled
    /// from `AVMIDIPlayer.duration` on load, so it matches what will play.
    private(set) var duration: TimeInterval = 0
    /// Position on the loaded file's timeline in seconds. Updated by load,
    /// transport, ticks and seeks so the preview pane / full player (ban-9af.7)
    /// can render and scrub even while stopped, where `state` carries no
    /// position.
    private(set) var position: TimeInterval = 0
    /// Start of the loop range, seconds; `nil` when no loop is set
    /// (ban-9af.7). Read-only outside: use `setLoopRange` / `markLoopStart`.
    private(set) var loopStart: TimeInterval?
    /// End of the loop range, seconds; the player wraps to `loopStart` when the
    /// position reaches it. See `loopStart`.
    private(set) var loopEnd: TimeInterval?
    /// `true` when a complete loop range is set (both ends).
    var isLoopActive: Bool { loopStart != nil && loopEnd != nil }

    /// Scrolling tablature for the loaded track (ban-3pc.1).
    ///
    /// Owned here rather than by the view: the player is app-owned and
    /// survives view switches, so tab state is identical in the full player and
    /// anywhere else that binds to this model, and it cannot be reset by a
    /// navigation pop. Built in `init` so it resolves paths against the same
    /// Documents directory the player does.
    let tablature: TablatureViewModel

    /// Animated fretboard for the loaded track (ban-3pc.2).
    ///
    /// Same ownership pattern as `tablature`, and fed from the tab document, so
    /// the lit positions are the exact string/fret the tab prints: one source,
    /// one clock, no second interpretation of the music.
    let fretboard: FretboardViewModel

    /// `true` while the transport is advancing. Lets the fretboard (and any
    /// later live surface) read liveness without pattern-matching `state`
    /// (ban-3pc.2, additive).
    var isPlaying: Bool {
        if case .playing = state { return true }
        return false
    }

    /// `true` while the 0.1 s progress timer is scheduled.
    ///
    /// Internal and read-only: a stopped transport's ticks are no-ops, so
    /// `position` cannot show whether the timer is still alive. ban-bo3 needs
    /// that bit to prove the natural-completion path cancels it.
    var isProgressTimerRunning: Bool { progressTimer != nil }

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
    /// Token identifying the current playback run (ban-dbp).
    ///
    /// `AVMIDIPlayer` invokes its `play(completionHandler:)` block from
    /// `stop()` as well as at the end of the file, and `pause()` stops the
    /// player to freeze the position. The completion that pause provokes used
    /// to run `finishNaturally()` a fraction of a second later and flip a
    /// paused run to `.stopped`, which also made `resume()` (guarded on
    /// `.paused`) a silent no-op. Each run now gets a fresh token; a handler
    /// whose token no longer matches belongs to a run that was paused,
    /// stopped, or replaced and is discarded.
    private var playbackGeneration = 0

    // MARK: - Lifecycle

    /// - Parameter documentsDirectory: root for relative `Track.filePath`s;
    ///   defaults to the app sandbox's Documents. Tests pass a temp directory.
    /// - Parameter now: clock for measuring played time. Tests inject a
    ///   controllable clock so a session's duration can be asserted without
    ///   waiting.
    init(documentsDirectory: URL? = nil, now: @escaping () -> Date = Date.init) {
        // No force-unwrap: this line runs before any view exists, and a
        // container that cannot be resolved should degrade to a writable
        // fallback rather than trap at launch. `TablatureViewModel` inherits the
        // same resolved directory, so the tab reads the same path the player
        // plays (ban-3pc.1 review MINOR).
        let documents = documentsDirectory
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        self.documentsDirectory = documents
        self.tablature = TablatureViewModel(documentsDirectory: documents)
        self.fretboard = FretboardViewModel()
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
            position = 0
            state = .stopped
            errorMessage = nil
            // Tab (ban-3pc.1): fret the file we just loaded. Started as a task
            // so the transport becomes interactive before a long tune finishes
            // parsing.
            tablature.clear()
            Task { await self.tablature.load(track: track) }
        } catch {
            duration = 0
            position = 0
            errorMessage = "Failed to load track: \(error.localizedDescription)"
        }
    }

    func play() {
        guard let player = midiPlayer else {
            errorMessage = "No track loaded."
            return
        }
        startPlaybackRun(on: player)
        startProgressTimer()
        beginPlaybackSegment()
        position = player.currentPosition
        state = .playing(
            currentPosition: player.currentPosition,
            duration: player.duration
        )
    }

    func pause() {
        guard let player = midiPlayer else { return }
        // Invalidate the run before stopping: AVMIDIPlayer invokes the run's
        // completion handler from `stop()`, and that completion is not the
        // file's natural end (ban-dbp).
        invalidatePlaybackRun()
        player.stop()
        stopProgressTimer()
        finishPlaybackSegment()
        position = player.currentPosition
        state = .paused(
            currentPosition: player.currentPosition,
            duration: player.duration
        )
    }

    func resume() {
        guard case .paused(let pausedAt, let pausedDuration) = state, let player = midiPlayer else { return }
        // Start from the position pause published, not whatever
        // `player.currentPosition` drifted to while `stop()` was taking effect:
        // that drift (tens of ms here) would otherwise make the progress bar
        // jump on every resume (ban-dbp).
        player.currentPosition = pausedAt
        startPlaybackRun(on: player)
        startProgressTimer()
        beginPlaybackSegment()
        // Publish `pausedAt` rather than re-reading the player: the run is
        // already advancing by the time a readback happens, and the first 0.1 s
        // tick corrects any difference a moment later.
        position = pausedAt
        state = .playing(currentPosition: pausedAt, duration: pausedDuration)
    }

    func stop() {
        // Closing the player ends the practice session first: `currentTrack` is
        // cleared below, and the practice log needs it (ban-02f.4).
        endPlaybackSession()
        // Same stop()-provoked completion as `pause()`: invalidate before
        // stopping so a late callback cannot turn `.idle` into `.stopped`.
        invalidatePlaybackRun()
        midiPlayer?.stop()
        stopProgressTimer()
        midiPlayer = nil
        currentTrack = nil
        duration = 0
        position = 0
        previewNotice = nil
        clearLoop()
        // Tab (ban-3pc.1): no file, no staff. Fretboard (ban-3pc.2) likewise.
        tablature.clear()
        fretboard.clear()
        state = .idle
    }

    /// Natural end of playback: the file ran to completion (the `play`
    /// completion handler, from both `play()` and `resume()`).
    ///
    /// Invalidates the 0.1 s progress timer as well as ending the session and
    /// stopping the transport. Leaving it scheduled — the pre-ban-bo3 behavior
    /// — kept the timer firing no-op ticks (they early-return on a non-`.playing`
    /// state) until the next stop/pause/load.
    private func finishNaturally() {
        stopProgressTimer()
        endPlaybackSession()
        state = .stopped
    }

    /// Starts `player` on a new run and registers that run's completion
    /// handler. Both `play()` and `resume()` go through here so the two call
    /// sites cannot drift apart on completion handling (ban-dbp).
    private func startPlaybackRun(on player: AVMIDIPlayer) {
        playbackGeneration &+= 1
        let generation = playbackGeneration
        player.play { [weak self] in
            // Completion — either the file ended naturally or `stop()` was
            // called on this run. Which one is decided by the token check.
            Task { @MainActor in
                self?.handlePlaybackCompletion(generation: generation)
            }
        }
    }

    /// Retires the current run so a completion it still owes (AVMIDIPlayer
    /// fires one from `stop()`) is discarded instead of ending the transport
    /// (ban-dbp). Must be called before any `stop()` on the player.
    private func invalidatePlaybackRun() {
        playbackGeneration &+= 1
    }

    /// Runs a completion handler on behalf of the run it was registered for.
    /// A token from a run that has since been paused, stopped, or replaced is
    /// a stale callback, not a natural end.
    private func handlePlaybackCompletion(generation: Int) {
        guard generation == playbackGeneration else { return }
        // Belt and braces: only a live transport can finish naturally.
        guard isPlaying else { return }
        finishNaturally()
    }

    /// Records a muted "not previewable yet" notice (ban-9af.7 review MINOR).
    /// `nil` clears it. A real load/selection is unaffected; `stop()` clears.
    func setPreviewNotice(_ notice: String?) {
        previewNotice = notice
    }

    /// Called from `TrackPlayerView.onAppear` so presentation success is
    /// observable without a UI-testing framework (see `playerViewAppearances`).
    func markPlayerPresented() {
        playerViewAppearances += 1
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

    // MARK: - Loop (ban-9af.7)

    /// Sets a loop range in seconds. Values are clamped to the loaded file's
    /// timeline; a range whose ends collapse (`end <= start`) is rejected and
    /// the previous range is kept, so a stray "B before A" never disables the
    /// loop by accident. `clearLoop()` is the explicit off switch.
    func setLoopRange(start: TimeInterval, end: TimeInterval) {
        let upper = max(0, duration)
        let clampedStart = min(max(0, start), upper)
        let clampedEnd = min(max(0, end), upper)
        guard clampedEnd > clampedStart else { return }
        loopStart = clampedStart
        loopEnd = clampedEnd
    }

    /// Makes the current position the loop start. Ignored when it would land
    /// at or after an already-set loop end.
    func markLoopStart() {
        if let end = loopEnd, position >= end { return }
        loopStart = position
    }

    /// Makes the current position the loop end. Ignored when it would land at
    /// or before an already-set loop start. With no A marked yet the value is
    /// stored as a pending end: nothing loops until `markLoopStart()` completes
    /// the range, which keeps playback behavior identical to `isLoopActive`
    /// and the UI readout.
    func markLoopEnd() {
        if let start = loopStart, position <= start { return }
        loopEnd = position
    }

    func clearLoop() {
        loopStart = nil
        loopEnd = nil
    }

    /// Pure boundary rule behind `tickProgress`: a position at or past the
    /// loop end returns to the loop start. `nil` means "no wrap this tick".
    /// A loop is only honored when BOTH ends are set, so the wrap outcome
    /// always agrees with `isLoopActive` — a pending "B without A" is stored
    /// for the next mark but must not silently rewind playback (review
    /// rev-20261130-021200-7609). Extracted so the wrap can be tested without
    /// running audio time.
    static func wrappedPosition(_ position: TimeInterval,
                                start: TimeInterval?,
                                end: TimeInterval?) -> TimeInterval? {
        guard let start, let end, position >= end else { return nil }
        return start
    }

    // MARK: - Seek

    /// Jumps to `position` seconds (bounds-clamped) and publishes it, so the
    /// progress bar follows the scrub even while stopped or paused, where the
    /// 0.1 s tick is not running.
    func seek(to position: TimeInterval) {
        guard let player = midiPlayer else { return }
        let clamped = max(0, min(position, player.duration))
        player.currentPosition = clamped
        self.position = clamped
        switch state {
        case .playing(_, let dur):
            state = .playing(currentPosition: clamped, duration: dur)
        case .paused(_, let dur):
            state = .paused(currentPosition: clamped, duration: dur)
        case .idle, .stopped:
            break
        }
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
        var pos = player.currentPosition
        let dur = player.duration

        // Loop check
        if let wrapped = Self.wrappedPosition(pos, start: loopStart, end: loopEnd) {
            player.currentPosition = wrapped
            pos = wrapped
        }

        position = pos
        state = .playing(currentPosition: pos, duration: dur)
    }

    private func resolveURL(for track: Track) -> URL {
        // Deliberately a plain join, unlike `TablatureViewModel.resolvedURL`
        // (ban-3pc.1), which refuses a stored path that escapes Documents: this
        // is the pre-existing ban-9af behavior every player test depends on, and
        // AVMIDIPlayer already fails closed on a path it cannot open. Tightening
        // it is a playback bead, not a tab one.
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