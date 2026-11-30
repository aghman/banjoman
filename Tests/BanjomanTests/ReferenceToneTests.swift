import XCTest
@testable import Banjoman

/// ban-if3.2 — reference tone logic: per-string frequency selection (pure math
/// over Tuning/BanjoString + A4 adjustment) and the sine/envelope generation
/// used by the realtime render closure. No audio hardware involved: the tone
/// generator object is only exercised through its pure/static surface.
final class ReferenceToneTests: XCTestCase {

    // MARK: - Helpers

    private static let semitones: [String: Int] = [
        "C": 0, "C#": 1, "D": 2, "D#": 3, "E": 4, "F": 5,
        "F#": 6, "G": 7, "G#": 8, "A": 9, "A#": 10, "B": 11,
    ]

    /// MIDI note number (C4 = 60, A4 = 69).
    private func midi(note: String, octave: Int) -> Int {
        (octave + 1) * 12 + Self.semitones[note]!
    }

    /// Equal-tempered target frequency at the given A4.
    private func idealFrequency(note: String, octave: Int, a4: Double) -> Double {
        a4 * pow(2.0, (Double(midi(note: note, octave: octave)) - 69.0) / 12.0)
    }

    private func cents(_ actual: Double, relativeTo target: Double) -> Double {
        1200.0 * log2(actual / target)
    }

    /// Count rising zero crossings in a unit sine rendered over `seconds`.
    /// Estimate = crossings / seconds, accurate to ±1 crossing (±1/seconds Hz).
    private func measuredFrequency(_ samples: [Float], seconds: Double) -> Double {
        var crossings = 0
        for i in 1..<(samples.count - 1) where samples[i] <= 0 && samples[i + 1] > 0 {
            crossings += 1
        }
        return Double(crossings) / seconds
    }

    // MARK: - Frequency selection (acceptance: within 1 cent)

    func testToneFrequencyUsesStringFrequencyAtConcertPitch() {
        let d4 = BanjoString(number: 1, note: "D", octave: 4, frequency: 293.7)
        XCTAssertEqual(ReferenceToneGenerator.toneFrequency(for: d4, a4: 440), 293.7, accuracy: 1e-9)
        XCTAssertEqual(ReferenceToneGenerator.toneFrequency(for: d4, a4: 432),
                       293.7 * (432.0 / 440.0), accuracy: 1e-9)
        XCTAssertEqual(ReferenceToneGenerator.toneFrequency(for: d4, a4: 466),
                       293.7 * (466.0 / 440.0), accuracy: 1e-9)
    }

    func testEveryPresetToneIsWithinOneCentOfEqualTemperament() {
        for tuning in Tuning.presets {
            for string in tuning.strings {
                let target = idealFrequency(note: string.note, octave: string.octave, a4: 440)
                let actual = ReferenceToneGenerator.toneFrequency(for: string, a4: 440)
                XCTAssertLessThan(abs(cents(actual, relativeTo: target)), 1.0,
                                  "\(tuning.name) string \(string.number) (\(string.note)\(string.octave)): "
                                  + "\(actual) Hz vs \(target) Hz — \(cents(actual, relativeTo: target))¢")
            }
        }
    }

    func testA4AdjustmentShiftsEveryToneByIdenticalCents() {
        let shift = cents(432.0, relativeTo: 440.0)  // ≈ −31.77 ¢
        for tuning in Tuning.presets {
            for string in tuning.strings {
                let base = ReferenceToneGenerator.toneFrequency(for: string, a4: 440)
                let shifted = ReferenceToneGenerator.toneFrequency(for: string, a4: 432)
                XCTAssertEqual(cents(shifted, relativeTo: base), shift, accuracy: 1e-9)
                // …and lands within 1 cent of the A4=432 tempered target.
                let ideal = idealFrequency(note: string.note, octave: string.octave, a4: 432)
                XCTAssertLessThan(abs(cents(shifted, relativeTo: ideal)), 1.0)
            }
        }
    }

    // MARK: - Sine generation (acceptance: within 1 cent, pure math)

    func testRenderedWaveformMatchesTargetFrequencyWithinOneCent() {
        // Worst resolution is the lowest fundamental (D3 ≈ 146.8 Hz):
        // ±1 crossing over a 20 s window → ±0.05 Hz → < 0.6 ¢.
        let seconds = 20.0
        for frequency in [146.8, 196.0, 246.9, 261.6, 293.7, 370.0, 392.0] {
            let samples = ReferenceToneGenerator.samples(
                frequency: frequency,
                sampleRate: ReferenceToneGenerator.sampleRate,
                frameCount: Int(20.0 * ReferenceToneGenerator.sampleRate)
            )
            XCTAssertEqual(samples.count, Int(seconds * ReferenceToneGenerator.sampleRate))
            XCTAssertEqual(samples[0], 0, accuracy: 1e-6, "sine starts at phase 0")
            let measured = measuredFrequency(samples, seconds: seconds)
            XCTAssertLessThan(abs(cents(measured, relativeTo: frequency)), 1.0,
                              "rendered \(frequency) Hz measured \(measured) Hz "
                              + "(\(cents(measured, relativeTo: frequency))¢)")
        }
    }

    func testRenderedWaveformReachesUnitAmplitude() {
        let samples = ReferenceToneGenerator.samples(
            frequency: 392.0,
            sampleRate: ReferenceToneGenerator.sampleRate,
            frameCount: 4410
        )
        let peak = samples.map(abs).max() ?? 0
        XCTAssertGreaterThan(peak, 0.99)
        XCTAssertLessThanOrEqual(peak, 1.0)
    }

    func testEnvelopeShapesAttackSustainAndRelease() {
        let ramp = 10
        let fadeOutFrom = 100
        func gain(_ frame: Int) -> Double {
            ReferenceToneGenerator.envelope(frame: frame, rampFrames: ramp,
                                            fadeOutFrom: fadeOutFrom, amplitude: 1.0)
        }
        XCTAssertEqual(gain(0), 0, accuracy: 1e-12)               // attack starts silent
        XCTAssertEqual(gain(5), 0.5, accuracy: 1e-12)             // attack midpoint
        XCTAssertEqual(gain(50), 1.0, accuracy: 1e-12)            // sustain
        XCTAssertEqual(gain(fadeOutFrom), 1.0, accuracy: 1e-12)   // release begins
        XCTAssertEqual(gain(fadeOutFrom + ramp / 2), 0.5, accuracy: 1e-12)
        XCTAssertEqual(gain(fadeOutFrom + ramp), 0, accuracy: 1e-12)   // fully closed
        XCTAssertEqual(gain(fadeOutFrom + 5 * ramp), 0, accuracy: 1e-12)
    }

    func testEnvelopeWithNoFadeStaysAtFullGain() {
        let gain = ReferenceToneGenerator.envelope(frame: 10_000, rampFrames: 10,
                                                   fadeOutFrom: nil, amplitude: 0.5)
        XCTAssertEqual(gain, 0.5, accuracy: 1e-12)
    }

    // MARK: - Generator safety rails (no audio I/O started)

    func testInvalidFrequenciesAreRejected() {
        let generator = ReferenceToneGenerator()
        XCTAssertFalse(generator.isPlaying)
        for bad in [0.0, -440.0, Double.nan, Double.infinity,
                    ReferenceToneGenerator.sampleRate, 999_999.0] {
            XCTAssertFalse(generator.start(frequency: bad), "\(bad) Hz must be rejected")
            XCTAssertFalse(generator.isPlaying)
            XCTAssertNil(generator.currentFrequency)
        }
        // stop()/cancel() on an idle generator must be safe no-ops.
        generator.stop()
        generator.cancel()
    }

    func testTailAndDurationConstantsMatchBead() {
        XCTAssertEqual(ReferenceToneGenerator.micTailSeconds, 2.0)
        XCTAssertGreaterThan(ReferenceToneGenerator.defaultDurationSeconds, 0)
        XCTAssertGreaterThan(ReferenceToneGenerator.amplitude, 0)
        XCTAssertLessThanOrEqual(ReferenceToneGenerator.amplitude, 1)
    }

    // MARK: - View model wiring (state only — no mic/engine start)

    @MainActor
    func testViewModelToneFrequencyTracksConcertPitchAndClamps() {
        let viewModel = TunerViewModel()
        let g5 = Tuning.openG.strings.first { $0.number == 5 }!  // G4, 392.0 Hz
        XCTAssertEqual(viewModel.toneFrequency(for: g5), 392.0, accuracy: 1e-9)
        XCTAssertFalse(viewModel.isTonePlaying)
        XCTAssertNil(viewModel.toneStringNumber)

        viewModel.setConcertPitch(432)
        XCTAssertEqual(viewModel.toneFrequency(for: g5), 392.0 * (432.0 / 440.0), accuracy: 1e-9)

        viewModel.setConcertPitch(500)   // clamps to 466
        XCTAssertEqual(viewModel.concertA4, 466)
        XCTAssertEqual(viewModel.toneFrequency(for: g5), 392.0 * (466.0 / 440.0), accuracy: 1e-9)

        viewModel.setConcertPitch(400)   // clamps to 415
        XCTAssertEqual(viewModel.concertA4, 415)
        XCTAssertEqual(viewModel.toneFrequency(for: g5), 392.0 * (415.0 / 440.0), accuracy: 1e-9)
    }

    @MainActor
    func testSelectingTuningStopsActiveTone() {
        let viewModel = TunerViewModel()
        // Without hardware playback, drive the public stop path: a stop on an
        // idle generator must leave tone state clean after a tuning switch.
        viewModel.selectTuning(.doubleC)
        XCTAssertFalse(viewModel.isTonePlaying)
        XCTAssertNil(viewModel.toneStringNumber)
        XCTAssertEqual(viewModel.selectedTuning.name, "Double C")
    }
}
