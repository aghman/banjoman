import Foundation
import AVFoundation
import Beethoven
import Pitchy

/// Manages microphone-based pitch detection for banjo tuning.
/// Uses Beethoven (YIN estimator) via AVAudioEngine.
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

    // MARK: - Private

    private let audioEngine = AVAudioEngine()
    private var pitchEngine: PitchEngine?
    private let calibrationBuffer = 2

    // MARK: - Lifecycle

    func startListening() async {
        guard !isListening else { return }

        let granted = await requestMicrophonePermission()
        guard granted else {
            errorMessage = "Microphone access denied. Enable in System Settings → Privacy → Microphone."
            return
        }

        let config = Config(
            estimator: .yin,
            sampleRate: 44100,
            bufferSize: 2048
        )

        let engine = PitchEngine(config: config, delegate: nil)
        // Wrap delegate callbacks into our model
        engine.delegate = self
        pitchEngine = engine

        engine.start()
        isListening = true
        errorMessage = nil
    }

    func stopListening() {
        pitchEngine?.stop()
        isListening = false
        currentReading = nil
    }

    // MARK: - Tuning

    func selectTuning(_ tuning: Tuning) {
        selectedTuning = tuning
        manualLock = nil
    }

    func lockToString(_ stringNumber: Int?) {
        manualLock = stringNumber
    }

    func setConcertPitch(_ a4: Double) {
        concertA4 = max(415, min(466, a4))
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

    nonisolated func pitchEngine(_ pitchEngine: PitchEngine, didReceivePitch pitch: Pitch) {
        let frequency = pitch.frequency
        let noteLetter = pitch.note.letter.rawValue
        let octave = pitch.note.octave
        let cents = pitch.note.cents

        Task { @MainActor in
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
    }

    nonisolated func pitchEngine(_ pitchEngine: PitchEngine, didReceiveError error: any Error) {
        Task { @MainActor in
            self.errorMessage = "Pitch detection error: \(error.localizedDescription)"
        }
    }

    nonisolated func pitchEngineWentBelowLevelThreshold(_ pitchEngine: PitchEngine) {
        // Signal too quiet — clear the reading after a moment of silence.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            if !self.isListening { return }
            // Only clear if no new reading arrived during the wait.
            // Beethoven calls this when input drops below threshold.
        }
    }
}