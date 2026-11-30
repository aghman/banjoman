import Foundation
import AVFoundation
import Tuna

/// Manages microphone-based pitch detection for banjo tuning.
/// Uses Tuna (Beethoven/Pitchy successor) — YIN estimator via AVAudioEngine.
@MainActor
@Observable
final class TunerViewModel {

    // MARK: - Published state

    private(set) var isListening = false
    private(set) var currentReading: PitchReading?
    private(set) var selectedTuning: Tuning = .openG
    private(set) var concertA4: Double = 440.0  // 415…466 Hz
    private(set) var manualLock: Int? = nil       // locked to string number if set
    private(set) var errorMessage: String?

    // Reference tone state (ban-if3.2)
    private(set) var isTonePlaying = false
    private(set) var toneStringNumber: Int?      // string whose tone is playing, if any

    // MARK: - Private

    private var pitchEngine: PitchEngine?
    private let toneGenerator = ReferenceToneGenerator()
    private var micMutedForTone = false          // mic was live when the tone started
    private var micResumeTask: Task<Void, Never>?

    // MARK: - Lifecycle

    func startListening() async {
        guard !isListening else { return }

        let granted = await requestMicrophonePermission()
        guard granted else {
            errorMessage = "Microphone access denied. Enable in System Settings → Privacy → Microphone."
            return
        }

        let engine = PitchEngine(
            bufferSize: 2048,
            estimationStrategy: .yin,
            delegate: self
        )
        pitchEngine = engine

        engine.start()
        isListening = true
        errorMessage = nil
    }

    func stopListening() {
        // Full teardown: pending tone, pending mic resume, mic engine.
        micResumeTask?.cancel()
        micResumeTask = nil
        micMutedForTone = false
        toneGenerator.cancel()
        isTonePlaying = false
        toneStringNumber = nil
        pitchEngine?.stop()
        isListening = false
        currentReading = nil
    }

    // MARK: - Tuning

    func selectTuning(_ tuning: Tuning) {
        stopReferenceTone()
        selectedTuning = tuning
        manualLock = nil
    }

    func lockToString(_ stringNumber: Int?) {
        manualLock = stringNumber
    }

    func setConcertPitch(_ a4: Double) {
        concertA4 = max(415, min(466, a4))
    }

    // MARK: - Reference tones (ban-if3.2)

    /// Frequency the reference tone for a string plays at, honoring the
    /// current concert pitch (A4 slider) via `BanjoString.adjustedFrequency`.
    func toneFrequency(for string: BanjoString) -> Double {
        ReferenceToneGenerator.toneFrequency(for: string, a4: concertA4)
    }

    /// Play/stop toggle backing the per-string buttons in TunerView.
    func toggleReferenceTone(for string: BanjoString) {
        if toneStringNumber == string.number {
            stopReferenceTone()
        } else {
            startReferenceTone(for: string)
        }
    }

    /// Plays a sine at the string's target frequency and mutes the mic for
    /// the duration plus a 2s tail, so output never feeds the needle.
    func startReferenceTone(for string: BanjoString) {
        let switchingStrings = isTonePlaying
        toneGenerator.onFinished = { [weak self] in
            Task { @MainActor in self?.handleToneFinished() }
        }
        guard toneGenerator.start(frequency: toneFrequency(for: string)) else {
            // start() tears down the previous session even on failure — if we
            // were mid-tone, close the session out and schedule the mic resume.
            if switchingStrings {
                isTonePlaying = false
                toneStringNumber = nil
                scheduleMicResume()
            }
            toneGenerator.onFinished = nil
            errorMessage = "Reference tone unavailable — check the audio output device."
            return
        }
        isTonePlaying = true
        toneStringNumber = string.number
        if !switchingStrings {
            // First tone of this session: capture mic state, then pause input.
            // A new press inside the previous tone's tail must preserve the
            // pending-resume intent (isListening is false until it elapses),
            // otherwise the mic would never come back.
            micResumeTask?.cancel()
            micResumeTask = nil
            micMutedForTone = isListening || micMutedForTone
            pauseMic()
        }
    }

    /// Fades out whatever tone is playing; the mic resumes after the tail.
    func stopReferenceTone() {
        guard isTonePlaying else { return }
        toneGenerator.stop()  // fade → onFinished → handleToneFinished
    }

    private func handleToneFinished() {
        guard isTonePlaying else { return }
        isTonePlaying = false
        toneStringNumber = nil
        scheduleMicResume()
    }

    private func scheduleMicResume() {
        guard micMutedForTone, !isTonePlaying else { return }
        // Keep the mic muted through the tail so string/body ring-out is not
        // read back as a live pitch.
        micResumeTask?.cancel()
        micResumeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(ReferenceToneGenerator.micTailSeconds * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.resumeMicIfMuted()
        }
    }

    private func pauseMic() {
        pitchEngine?.stop()
        isListening = false
        currentReading = nil
    }

    private func resumeMicIfMuted() {
        guard micMutedForTone, !isTonePlaying else { return }
        micMutedForTone = false
        micResumeTask = nil
        guard pitchEngine != nil else { return }
        // Tuna restarts cleanly: InputSignalTracker.stop() drops its engine
        // and start() rebuilds it.
        pitchEngine?.start()
        isListening = true
        errorMessage = nil
    }

    // MARK: - Helpers

    private func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { cont in
            AVAudioApplication.requestRecordPermission { granted in
                cont.resume(returning: granted)
            }
        }
    }

    /// Match an observed frequency to the closest string in the current tuning.
    private func detectString(for frequency: Double) -> Int? {
        let strings = selectedTuning.strings.sorted { $0.number > $1.number }
        var best: (string: Int, cents: Double)?
        for s in strings {
            let target = s.adjustedFrequency(a4: concertA4)
            let cents = 1200 * log2(frequency / target)
            if best == nil || abs(cents) < abs(best!.cents) {
                best = (s.number, cents)
            }
        }
        guard let best, abs(best.cents) < 600 else { return nil }
        return best.string
    }
}

// MARK: - PitchEngineDelegate

extension TunerViewModel: PitchEngineDelegate {

    nonisolated func pitchEngine(_ pitchEngine: PitchEngine, didReceive result: Result<Tuna.Pitch, Error>) {
        switch result {
        case .success(let pitch):
            let frequency = pitch.frequency
            let noteLetter = pitch.note.letter.rawValue
            let octave = pitch.note.octave
            let cents = pitch.closestOffset.cents

            Task { @MainActor in
                // Needle stays frozen while a reference tone owns the room.
                guard !self.isTonePlaying else { return }
                let detected = self.manualLock ?? self.detectString(for: frequency)

                let reading = PitchReading(
                    frequency: frequency,
                    note: noteLetter,
                    octave: octave,
                    cents: cents,
                    detectedString: detected
                )
                self.currentReading = reading
            }

        case .failure(let error):
            if case PitchEngine.Error.levelBelowThreshold = error {
                // Signal too quiet — 300ms grace period before clearing.
                return
            }
            Task { @MainActor in
                self.errorMessage = "Pitch detection error: \(error.localizedDescription)"
            }
        }
    }
}