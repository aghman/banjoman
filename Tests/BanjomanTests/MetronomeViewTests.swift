import XCTest
@testable import Banjoman

/// Tap-tempo suite for ban-959.2. Acceptance criterion: estimates land
/// within ±2 BPM of a steady tap. Pure math — no audio hardware involved.
final class TapTempoTests: XCTestCase {

    /// Feeds `taps` evenly spaced hits for a target BPM and returns the
    /// final estimate.
    private func steadyEstimate(for target: Double, taps: Int = 12) -> Double? {
        var tempo = TapTempo()
        let interval = 60.0 / target
        var estimate: Double?
        for n in 0..<taps {
            estimate = tempo.tap(at: Double(n) * interval)
        }
        return estimate
    }

    func testSteadyTapsAreWithinTwoBPM() {
        for target in [40.0, 60, 80, 100, 120, 138, 160, 172, 200, 240] {
            guard let estimate = steadyEstimate(for: target) else {
                return XCTFail("no estimate for steady \(target) BPM taps")
            }
            XCTAssertLessThanOrEqual(abs(estimate - target), 2.0,
                                     "steady \(target) BPM estimated as \(estimate)")
        }
    }

    func testSteadyTapsWithHumanJitterStayWithinTwoBPM() {
        // Realistic ±3 ms wobble around 120 BPM (500 ms nominal interval).
        let offsets: [TimeInterval] =
            [0, 0.003, -0.002, 0.001, -0.003, 0.002, 0.0, -0.001, 0.003, -0.002, 0.001, 0.0]
        var tempo = TapTempo()
        var last: Double?
        for (n, offset) in offsets.enumerated() {
            last = tempo.tap(at: Double(n) * 0.5 + offset)
        }
        XCTAssertEqual(last ?? .nan, 120, accuracy: 2.0)
    }

    func testFirstTapHasNoEstimateAndSecondTapDoes() {
        var tempo = TapTempo()
        XCTAssertNil(tempo.tap(at: 0), "a single tap cannot have a tempo")
        let estimate = tempo.tap(at: 0.5)
        XCTAssertEqual(estimate ?? .nan, 120, accuracy: 0.0001)
    }

    func testStaleGapRestartsSequence() {
        var tempo = TapTempo()
        XCTAssertNil(tempo.tap(at: 0))
        XCTAssertNotNil(tempo.tap(at: 0.5))
        XCTAssertNil(tempo.tap(at: 5.0), "a pause longer than maxGap must not yield a tempo")
        // The sequence continues from the post-pause tap alone.
        XCTAssertEqual(tempo.tap(at: 5.6) ?? .nan, 100, accuracy: 0.0001)
    }

    func testDoubleHitIsDiscardedWithoutBendingTempo() {
        var tempo = TapTempo()
        // Steady 120 BPM taps with a stray 40 ms flam after the second one.
        for time in [0.0, 0.5, 0.54, 1.0, 1.5, 2.0] {
            _ = tempo.tap(at: time)
        }
        XCTAssertEqual(tempo.intervals, [0.5, 0.5, 0.5, 0.5],
                       "flam must not enter the gap list")
        XCTAssertEqual(tempo.estimate ?? .nan, 120, accuracy: 0.0001)
    }

    func testEstimateIsClampedToEngineRange() {
        var slow = TapTempo()
        XCTAssertNil(slow.tap(at: 0))
        // 3.4 s gap = 17.6 BPM → clamped to the engine floor of 20.
        XCTAssertEqual(slow.tap(at: 3.4), 20)

        var fast = TapTempo()
        XCTAssertNil(fast.tap(at: 0))
        // 0.2 s gap = exactly the 300 BPM ceiling.
        XCTAssertEqual(fast.tap(at: 0.2) ?? .nan, 300, accuracy: 0.0001)
    }

    func testOldGapsFallOutOfTheWindow() {
        // Start at 120, switch to 100 (600 ms): within maxIntervals the
        // median follows the new pace instead of being anchored to history.
        var tempo = TapTempo()
        for n in 0..<4 { _ = tempo.tap(at: Double(n) * 0.5) }
        var time = 1.5
        var estimate: Double?
        for _ in 0..<8 {
            estimate = tempo.tap(at: time)
            time += 0.6
        }
        XCTAssertEqual(estimate ?? .nan, 100, accuracy: 2.0)
    }
}

/// View-model state suite for ban-959.2: acceptance criterion "state survives
/// view switches". The running app reuses one app-owned model across switches
/// (MetronomeView stores no config itself — asserted below); these tests pin
/// the same values surviving model re-creation through UserDefaults, which is
/// the mechanism that makes the state robust even beyond view identity.
@MainActor
final class MetronomeViewModelTests: XCTestCase {

    /// Audio must never be instantiated by unit tests; the model is lazy and
    /// none of these tests call start()/toggleRunning().
    private static func noAudioEngine() -> MetronomeEngine {
        fatalError("MetronomeViewModelTests must not create a MetronomeEngine")
    }

    private func makeSuite() -> (UserDefaults, String) {
        let name = "ban-959.2.\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    private func makeModel(in suite: UserDefaults) -> MetronomeViewModel {
        MetronomeViewModel(defaults: suite, engineFactory: Self.noAudioEngine)
    }

    func testFreshModelUsesDocumentedDefaults() {
        let (suite, name) = makeSuite()
        defer { suite.removePersistentDomain(forName: name) }
        let model = makeModel(in: suite)
        XCTAssertEqual(model.bpm, 120)
        XCTAssertEqual(model.timeSignature, .fourFour)
        XCTAssertEqual(model.subdivision, .quarter)
        XCTAssertTrue(model.accentDownbeat)
        XCTAssertEqual(model.volume, 0.8, accuracy: 0.0001)
        XCTAssertFalse(model.isRunning)
        XCTAssertNil(model.currentPosition)
    }

    func testSettingsSurviveModelRecreation() {
        let (suite, name) = makeSuite()
        defer { suite.removePersistentDomain(forName: name) }

        let first = makeModel(in: suite)
        first.setBPM(96)
        first.setTimeSignature(.sixEight)
        first.setSubdivision(.triplet)
        first.setVolume(0.4)
        first.setAccentDownbeat(false)

        let second = makeModel(in: suite)
        XCTAssertEqual(second.bpm, 96, accuracy: 0.0001)
        XCTAssertEqual(second.timeSignature, .sixEight)
        XCTAssertEqual(second.subdivision, .triplet)
        XCTAssertEqual(second.volume, 0.4, accuracy: 0.0001)
        XCTAssertFalse(second.accentDownbeat)
    }

    func testPersistedValuesUpdateOnEveryChange() {
        let (suite, name) = makeSuite()
        defer { suite.removePersistentDomain(forName: name) }

        let model = makeModel(in: suite)
        model.setBPM(150)
        XCTAssertEqual(makeModel(in: suite).bpm, 150, accuracy: 0.0001)
        model.setTimeSignature(.threeFour)
        XCTAssertEqual(makeModel(in: suite).timeSignature, .threeFour)
    }

    func testBPMClampedToEngineRange() {
        let (suite, name) = makeSuite()
        defer { suite.removePersistentDomain(forName: name) }
        let model = makeModel(in: suite)
        model.setBPM(5)
        XCTAssertEqual(model.bpm, 20)
        model.setBPM(1000)
        XCTAssertEqual(model.bpm, 300)
    }

    func testVolumeClampedToUnitRange() {
        let (suite, name) = makeSuite()
        defer { suite.removePersistentDomain(forName: name) }
        let model = makeModel(in: suite)
        model.setVolume(1.5)
        XCTAssertEqual(model.volume, 1)
        model.setVolume(-1)
        XCTAssertEqual(model.volume, 0)
    }

    func testSteadyRegisterTapLandsWithinTwoBPM() {
        let (suite, name) = makeSuite()
        defer { suite.removePersistentDomain(forName: name) }
        let model = makeModel(in: suite)
        let start = Date(timeIntervalSinceReferenceDate: 0)
        // 150 BPM = 400 ms interval, 10 taps.
        for n in 0..<10 {
            model.registerTap(at: start.addingTimeInterval(Double(n) * 0.4))
        }
        XCTAssertLessThanOrEqual(abs(model.bpm - 150), 2.0)
        XCTAssertEqual(model.displayBPM, 150)
    }

    func testManualTempoChangeInvalidatesTapSequence() {
        let (suite, name) = makeSuite()
        defer { suite.removePersistentDomain(forName: name) }
        let model = makeModel(in: suite)
        let start = Date(timeIntervalSinceReferenceDate: 0)
        for n in 0..<6 {
            model.registerTap(at: start.addingTimeInterval(Double(n) * 0.5))
        }
        XCTAssertEqual(model.bpm, 120, accuracy: 0.0001)

        model.setBPM(200)
        // One tap after a manual change must not fabricate an estimate…
        model.registerTap(at: start.addingTimeInterval(10))
        XCTAssertEqual(model.bpm, 200, accuracy: 0.0001)
        // …but a fresh pair of taps establishes a new tempo.
        model.registerTap(at: start.addingTimeInterval(10.5))
        XCTAssertEqual(model.bpm, 120, accuracy: 0.0001)
    }

    func testBeatCountTracksTimeSignature() {
        let (suite, name) = makeSuite()
        defer { suite.removePersistentDomain(forName: name) }
        let model = makeModel(in: suite)
        XCTAssertEqual(model.beatCount, 4)
        model.setTimeSignature(.threeFour)
        XCTAssertEqual(model.beatCount, 3)
        model.setTimeSignature(.sixEight)
        XCTAssertEqual(model.beatCount, 6)
    }

    func testActiveBeatNilWhileStoppedAndStopIsIdempotent() {
        let (suite, name) = makeSuite()
        defer { suite.removePersistentDomain(forName: name) }
        let model = makeModel(in: suite)
        XCTAssertNil(model.activeBeat)
        model.stop()  // stop before ever starting must be safe
        XCTAssertFalse(model.isRunning)
        XCTAssertNil(model.currentPosition)
    }

    /// Structural guarantee behind "state survives view switches": the view
    /// stores only the model reference. If someone adds @State config to
    /// MetronomeView, switching modules would reset it and this test fails.
    func testViewHoldsNoConfigState() {
        let (suite, name) = makeSuite()
        defer { suite.removePersistentDomain(forName: name) }
        let model = makeModel(in: suite)
        let view = MetronomeView(model: model)
        let stored = Mirror(reflecting: view).children.compactMap(\.label)
        XCTAssertEqual(stored, ["model"],
                       "MetronomeView must not hold view-local state — it lives in the app-owned model")
    }
}
