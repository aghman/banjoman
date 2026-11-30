import XCTest
import AVFoundation
@testable import Banjoman

/// Metronome engine timing suite. Everything here runs without audio hardware:
/// the click grid math is what the engine schedules against, so drift is proven
/// here rather than heard.
final class MetronomeTests: XCTestCase {

    // MARK: - Configuration

    func testBPMIsClampedToSupportedRange() {
        let base = MetronomeTiming(bpm: 120, timeSignature: .fourFour, subdivision: .quarter)
        XCTAssertEqual(base.bpm, 120)

        XCTAssertEqual(MetronomeTiming(bpm: 5, timeSignature: .fourFour, subdivision: .quarter).bpm, 20)
        XCTAssertEqual(MetronomeTiming(bpm: 999, timeSignature: .fourFour, subdivision: .quarter).bpm, 300)
        XCTAssertEqual(MetronomeTiming(bpm: 20, timeSignature: .fourFour, subdivision: .quarter).bpm, 20)
        XCTAssertEqual(MetronomeTiming(bpm: 300, timeSignature: .fourFour, subdivision: .quarter).bpm, 300)
        XCTAssertEqual(MetronomeTiming(bpm: .nan, timeSignature: .fourFour, subdivision: .quarter).bpm, 120)
    }

    func testTimeSignatureRangeIsTwoFourThroughSixEight() {
        for beats in 2...6 {
            for unit in [4, 8] {
                XCTAssertNotNil(MetronomeTimeSignature(beats: beats, beatUnit: unit))
            }
        }
        XCTAssertNil(MetronomeTimeSignature(beats: 1, beatUnit: 4))
        XCTAssertNil(MetronomeTimeSignature(beats: 7, beatUnit: 8))
        XCTAssertNil(MetronomeTimeSignature(beats: 4, beatUnit: 2))
        XCTAssertEqual(MetronomeTimeSignature.presets.map(\.displayName),
                       ["2/4", "3/4", "4/4", "5/4", "6/8"])
    }

    func testSubdivisionMultipliesClicksPerBeat() {
        let timing = MetronomeTiming(bpm: 120, timeSignature: .fourFour, subdivision: .triplet)
        XCTAssertEqual(timing.clicksPerBeat, 3)
        XCTAssertEqual(timing.clicksPerBar, 12)
        XCTAssertEqual(timing.secondsPerClick, 0.5 / 3.0, accuracy: 1e-12)
        XCTAssertEqual(timing.clickTime(forClickIndex: 3), 0.5, accuracy: 1e-12)
    }

    func testSixEightBarSpan() {
        // 6/8 counted in eighth notes: six beats of 0.5 s at 120 BPM = 3 s per bar.
        let timing = MetronomeTiming(bpm: 120, timeSignature: .sixEight, subdivision: .quarter)
        XCTAssertEqual(timing.clicksPerBar, 6)
        XCTAssertEqual(timing.clickTime(forClickIndex: 6), 3.0, accuracy: 1e-12)
        XCTAssertTrue(timing.isAccent(clickIndex: 0))
        XCTAssertTrue(timing.isAccent(clickIndex: 6))
        XCTAssertFalse(timing.isAccent(clickIndex: 4))
    }

    // MARK: - 10-minute drift (acceptance criterion)

    func testTenMinutesAt120BPMDoesNotDrift() {
        let timing = MetronomeTiming(bpm: 120, timeSignature: .fourFour, subdivision: .quarter)
        let duration: TimeInterval = 600
        let finalIndex = timing.clickIndex(atTime: duration)
        XCTAssertEqual(finalIndex, 1200, "120 BPM for 10 min is 1200 quarter-note clicks after the downbeat")

        // Exact arithmetic: the last click lands on 600.000 s, not 600 ± whatever
        // accumulated over 1200 additions.
        XCTAssertEqual(timing.clickTime(forClickIndex: finalIndex), 600.0, accuracy: 1e-9)

        var worstError: TimeInterval = 0
        for index in 0...finalIndex {
            XCTAssertEqual(timing.clickTime(forClickIndex: index),
                           Double(index) * 0.5, accuracy: 1e-12)
            worstError = max(worstError, abs(timing.clickTime(forClickIndex: index) - Double(index) * 0.5))
        }
        XCTAssertLessThan(worstError, 1e-9)
    }

    /// Replays the engine's own scheduling loop (50 ms ticks, 1 s look-ahead) for
    /// ten minutes and checks the frames it would hand to `AVAudioPlayerNode`:
    /// every click scheduled exactly once, at the ideal frame ± half a sample.
    func testSchedulerLoopSchedulesEveryClickWithinHalfASample() {
        for sampleRate in [44_100.0, 48_000.0] {
            for bpm in [20.0, 120.0, 300.0] {
                verifySchedulerLoop(bpm: bpm, subdivision: .sixteenth, sampleRate: sampleRate)
            }
        }
    }

    private func verifySchedulerLoop(bpm: Double, subdivision: MetronomeSubdivision, sampleRate: Double) {
        let timing = MetronomeTiming(bpm: bpm, timeSignature: .fiveFour, subdivision: subdivision)
        let origin: Int64 = 2048                       // arbitrary anchor beyond the lead-in
        let horizon = Int64(MetronomeEngine.lookAhead * sampleRate)
        let tickFrames = Int64(MetronomeEngine.schedulerInterval * sampleRate)
        let endFrame = Int64(600 * sampleRate)

        var playhead: Int64 = 0
        var nextIndex: Int64 = 0
        var frames: [Int64: Int64] = [:]

        while playhead < endFrame {
            while origin + timing.frameOffset(forClickIndex: nextIndex, sampleRate: sampleRate)
                    <= playhead + horizon {
                let frame = origin + timing.frameOffset(forClickIndex: nextIndex, sampleRate: sampleRate)
                if frame >= playhead {
                    XCTAssertNil(frames[nextIndex], "click \(nextIndex) scheduled twice")
                    frames[nextIndex] = frame
                }
                nextIndex += 1
            }
            playhead += tickFrames
        }

        let label = "bpm \(bpm) \(subdivision.displayName) @ \(sampleRate) Hz"
        let lastIndex = timing.clickIndex(atTime: 600)
        for index in 0...lastIndex {
            guard let frame = frames[index] else {
                XCTFail("click \(index) never scheduled (\(label))")
                return
            }
            let exact = Double(origin) + timing.clickTime(forClickIndex: index) * sampleRate
            XCTAssertLessThanOrEqual(abs(Double(frame) - exact), 0.5,
                                     "click \(index) off by more than half a sample (\(label))")
            XCTAssertEqual(frame, origin + timing.frameOffset(forClickIndex: index, sampleRate: sampleRate))
        }

        // No duplicates or reordering: the map holds every index 0…lastIndex.
        // It can hold a few more — the loop keeps scheduling into the final
        // look-ahead window past the ten-minute mark.
        XCTAssertGreaterThanOrEqual(frames.count, Int(lastIndex) + 1, label)
        let ordered = frames.keys.sorted().map { frames[$0]! }
        XCTAssertEqual(ordered, ordered.sorted(), "frames must be monotonic (\(label))")
    }

    // MARK: - Accents

    func testAccentsFallOnEveryDownbeatForAllPresets() {
        for signature in MetronomeTimeSignature.presets {
            for subdivision in MetronomeSubdivision.allCases {
                let timing = MetronomeTiming(bpm: 132, timeSignature: signature, subdivision: subdivision)
                let lastIndex = timing.clickIndex(atTime: 600)
                var accents = 0
                for index in 0...lastIndex {
                    let expected = index % Int64(timing.clicksPerBar) == 0
                    XCTAssertEqual(timing.isAccent(clickIndex: index), expected,
                                   "\(signature.displayName) \(subdivision.displayName) click \(index)")
                    if expected {
                        accents += 1
                        let position = timing.position(forClickIndex: index)
                        XCTAssertEqual(position.subdivision, 1)
                        XCTAssertEqual(position.beat, 1)
                        XCTAssertTrue(position.isDownbeat)
                    }
                }
                XCTAssertEqual(accents, Int(lastIndex) / timing.clicksPerBar + 1,
                               "one accent per bar over 10 minutes (\(signature.displayName) \(subdivision.displayName))")
            }
        }
    }

    func testPositionMapping() {
        let timing = MetronomeTiming(bpm: 120, timeSignature: .threeFour, subdivision: .eighth)
        // clicksPerBar = 6, clicksPerBeat = 2
        XCTAssertEqual(timing.position(forClickIndex: 0).bar, 1)
        XCTAssertEqual(timing.position(forClickIndex: 0).beat, 1)
        XCTAssertEqual(timing.position(forClickIndex: 1).beat, 1)
        XCTAssertEqual(timing.position(forClickIndex: 1).subdivision, 2)
        XCTAssertEqual(timing.position(forClickIndex: 2).beat, 2)
        XCTAssertEqual(timing.position(forClickIndex: 5).beat, 3)
        XCTAssertEqual(timing.position(forClickIndex: 6).bar, 2)
        XCTAssertEqual(timing.position(forClickIndex: 6).beat, 1)
        XCTAssertTrue(timing.position(forClickIndex: 6).isDownbeat)
        XCTAssertFalse(timing.position(forClickIndex: 5).isDownbeat)
    }

    func testContinuingIndexKeepsBarAndBeatAcrossSignatureChange() {
        let from = MetronomeTiming(bpm: 120, timeSignature: .fourFour, subdivision: .eighth)
        let to = MetronomeTiming(bpm: 90, timeSignature: .sixEight, subdivision: .eighth)
        // Bar 3, beat 2, second eighth note of 4/4.
        let position = from.position(forClickIndex: Int64(2 * from.clicksPerBar + 2))
        XCTAssertEqual(position.bar, 3)
        XCTAssertEqual(position.beat, 2)

        let next = to.continuingIndex(after: position)
        let mapped = to.position(forClickIndex: next)
        XCTAssertEqual(mapped.bar, 3, "bar carries over")
        XCTAssertEqual(mapped.beat, 2, "next click is on the carried-over beat")
        XCTAssertEqual(mapped.subdivision, 2)
    }

    // MARK: - Click samples (no hardware needed)

    func testClickBuffersAreGeneratedAccentedLouderAndFullyDecayed() {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) else {
            return XCTFail("could not build test format")
        }
        guard let accent = MetronomeClickFactory.clickBuffer(format: format, accented: true),
              let normal = MetronomeClickFactory.clickBuffer(format: format, accented: false),
              let accentData = accent.floatChannelData?[0],
              let normalData = normal.floatChannelData?[0] else {
            return XCTFail("click buffers not generated")
        }

        let expectedFrames = AVAudioFrameCount((MetronomeClickFactory.duration * 44_100).rounded())
        XCTAssertEqual(accent.frameLength, expectedFrames)
        XCTAssertEqual(normal.frameLength, expectedFrames)

        func peak(_ data: UnsafePointer<Float>, _ count: Int) -> Float {
            (0..<count).map { abs(data[$0]) }.max() ?? 0
        }
        let count = Int(expectedFrames)
        let accentPeak = peak(accentData, count)
        let normalPeak = peak(normalData, count)

        XCTAssertGreaterThan(accentPeak, normalPeak, "downbeat click must be louder")
        XCTAssertLessThanOrEqual(accentPeak, 1.0, "must not clip")
        XCTAssertGreaterThan(normalPeak, 0.1)
        // Silent tails: the buffer ends without a pop and fits inside even a
        // 300 BPM sixteenth note (50 ms).
        XCTAssertLessThan(abs(accentData[count - 1]), 0.001)
        XCTAssertLessThan(MetronomeClickFactory.duration, 0.05)
    }
}
