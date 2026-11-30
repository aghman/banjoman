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

    // MARK: - Private

    private var midiPlayer: AVMIDIPlayer?
    private var soundFontURL: URL?
    private var progressTimer: Timer?
    private var loopStart: TimeInterval?
    private var loopEnd: TimeInterval?

    // MARK: - Lifecycle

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
            state = .stopped
            errorMessage = nil
        } catch {
            errorMessage = "Failed to load track: \(error.localizedDescription)"
        }
    }

    func play() {
        guard let player = midiPlayer else {
            errorMessage = "No track loaded."
            return
        }
        player.play {
            // Completion — playback ended naturally.
            Task { @MainActor in
                self.state = .stopped
            }
        }
        startProgressTimer()
        state = .playing(
            currentPosition: player.currentPosition,
            duration: player.duration
        )
    }

    func pause() {
        guard let player = midiPlayer else { return }
        player.stop()
        stopProgressTimer()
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
                self.state = .stopped
            }
        }
        startProgressTimer()
        state = .playing(
            currentPosition: player.currentPosition,
            duration: player.duration
        )
    }

    func stop() {
        midiPlayer?.stop()
        stopProgressTimer()
        midiPlayer = nil
        currentTrack = nil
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
        let docs = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask
        ).first!
        return docs.appendingPathComponent(track.filePath)
    }
}