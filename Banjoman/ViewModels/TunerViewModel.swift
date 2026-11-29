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

    // MARK: - Private

    private var pitchEngine: PitchEngine?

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

    nonisolated func pitchEngine(_ pitchEngine: PitchEngine, didReceive result: Result<Tuna.Pitch, Error>) {
        switch result {
        case .success(let pitch):
            let frequency = pitch.frequency
            let noteLetter = pitch.note.letter.rawValue
            let octave = pitch.note.octave
            let cents = pitch.closestOffset.cents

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