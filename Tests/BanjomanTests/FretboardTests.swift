import XCTest
@testable import Banjoman

/// Model tests for the animated fretboard (ban-3pc.2).
///
/// The acceptance criterion — "highlights match sounding notes within one frame
/// at 120 BPM" — is proved here in the pure layer (clock + events), and the
/// view's link to it in `FretboardHostedViewTests`. The frame rate the AC means
/// is the display's: 1/60 s. The player tick (0.1 s) and the play-along poll
/// (0.12 s) are 6–7 frames wide, so a highlight driven straight from ticks
/// cannot meet the window; the anchored clock interpolation is the mechanism
/// under test.
@MainActor
final class FretboardTests: XCTestCase {

    // MARK: - Helpers

    /// 60 fps is the AC's frame.
    private let frameSeconds = 1.0 / 60.0
    /// 120 BPM quarter note.
    private let beat = 0.5

    /// A fixed epoch so every test drives wall time explicitly; nothing here
    /// waits on the real clock.
    private func date(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSinceReferenceDate: 100_000 + seconds)
    }

    /// Quarter-note melody walking up the neck, one note per beat at 120 BPM,
    /// fretted through the tab's own rule so string/fret is exactly what the
    /// document would print.
    private func melodyDocument(beats: Int = 8) -> TablatureDocument {
        let pitches = [55, 57, 59, 60, 62, 64, 65, 67, 69, 71, 72, 74]
        var notes: [TablatureNote] = []
        for index in 0..<beats {
            let midi = pitches[index % pitches.count]
            let position = TablatureFretting.bestPosition(forMIDI: midi, tuning: .openG)!
            notes.append(TablatureNote(
                id: index, string: position.string, fret: position.fret,
                midiNote: midi, time: Double(index) * beat, duration: beat))
        }
        return TablatureDocument(
            tuning: .openG, notes: notes,
            duration: Double(beats) * beat,
            secondsPerMeasure: beat * 4,
            unplayableNoteCount: 0)
    }

    private func positions(_ frame: FretboardFrame) -> Set<String> {
        Set(frame.markers.map { "\($0.string):\($0.fret)" })
    }

    // MARK: - Geometry

    func testNeckIsFiveStringsOverTwentyTwoFrets() {
        XCTAssertEqual(FretboardGeometry.stringCount, 5)
        XCTAssertEqual(FretboardGeometry.fretCount, 22)
        XCTAssertEqual(FretboardGeometry.wireFrets.count, 23)  // nut + 22 wires
    }

    func testFretSpacingDiminishesTowardTheBody() {
        let geometry = FretboardGeometry()
        XCTAssertEqual(geometry.x(wireFret: 0), 0, accuracy: 1e-12)
        XCTAssertEqual(geometry.x(wireFret: 22), 1, accuracy: 1e-12)
        let first = geometry.x(wireFret: 1) - geometry.x(wireFret: 0)
        let octave = geometry.x(wireFret: 13) - geometry.x(wireFret: 12)
        XCTAssertLessThan(octave, first, "real frets crowd together going up the neck")
        for fret in 1...FretboardGeometry.fretCount {
            XCTAssertGreaterThan(geometry.x(wireFret: fret), geometry.x(wireFret: fret - 1))
        }
    }

    func testStringsMatchTabOrderAndDroneStartsAtTheFifthFret() {
        let geometry = FretboardGeometry()
        // Top row is the 5th string — the same order the tab staff prints.
        XCTAssertEqual(geometry.y(string: 5), 0, accuracy: 1e-12)
        XCTAssertEqual(geometry.y(string: 1), 1, accuracy: 1e-12)
        for string in 1..<5 {
            XCTAssertLessThan(geometry.y(string: string + 1), geometry.y(string: string),
                              "higher-numbered strings print above lower ones")
        }
        // The drone line begins at its 5th-fret position; the long strings at
        // the nut. This is the "shorter, starts at 5th fret" from ARCHITECTURE.
        XCTAssertEqual(geometry.lineStartX(string: 5), geometry.x(wireFret: 5))
        XCTAssertGreaterThan(geometry.lineStartX(string: 5), 0)
        for string in 1...4 {
            XCTAssertEqual(geometry.lineStartX(string: string), 0)
        }
    }

    func testOpenStringDotSitsLeftOfTheNutWithinTheCanvas() {
        let geometry = FretboardGeometry()
        XCTAssertLessThan(geometry.x(fret: 0), 0, "an open dot belongs to the nut side")
        XCTAssertGreaterThan(geometry.x(fret: 0), -FretboardView.xPad * 2,
                             "…but still inside the padding the renderer draws with")
    }

    // MARK: - Events

    func testDocumentEventsLightTheTabFrettedPositions() {
        let document = melodyDocument(beats: 4)
        let fretboard = FretboardViewModel()
        fretboard.load(document: document)
        XCTAssertEqual(fretboard.events.count, 4)
        // Same string/fret as the tab prints, same half-open active window.
        for (event, note) in zip(fretboard.events, document.notes) {
            XCTAssertEqual(event.string, note.string)
            XCTAssertEqual(event.fret, note.fret)
            XCTAssertEqual(event.start, note.time, accuracy: 1e-12)
            XCTAssertEqual(event.end, note.endTime, accuracy: 1e-12)
        }
        let atTwo = fretboard.frame(atTime: 2.0 - frameSeconds)
        XCTAssertEqual(atTwo.markers.count, 1)
        XCTAssertEqual(atTwo.markers.first?.fret, document.notes.last?.fret)
    }

    func testNilDocumentClearsTheBoard() {
        let fretboard = FretboardViewModel()
        fretboard.load(document: melodyDocument())
        XCTAssertFalse(fretboard.events.isEmpty)
        fretboard.load(document: nil)
        XCTAssertTrue(fretboard.events.isEmpty)
        XCTAssertNil(fretboard.notice)
    }

    func testExpectedNotesAreFrettedWithTheTabRule() {
        let fretboard = FretboardViewModel()
        // C4 = 60 in Open G (gDGBD): cheapest position is the 2nd string,
        // 1st fret — what TablatureFretting picks for the tab too.
        fretboard.load(expectedNotes: [PlayAlongNote(midiNote: 60, start: 0, duration: 0.5)])
        XCTAssertEqual(fretboard.events.count, 1)
        let event = fretboard.events[0]
        XCTAssertEqual(event.string, 2)
        XCTAssertEqual(event.fret, 1)
        let markers = fretboard.frame(atTime: 0.25).markers
        XCTAssertEqual(Set(markers.map { "\($0.string):\($0.fret)" }), ["2:1"])
    }

    func testUnfrettatableExpectedNotesAreSkippedWithANotice() {
        let fretboard = FretboardViewModel()
        // MIDI 30 is below every open string of Open G: no position exists.
        fretboard.load(expectedNotes: [PlayAlongNote(midiNote: 30, start: 0, duration: 0.5)])
        XCTAssertTrue(fretboard.events.isEmpty)
        XCTAssertNotNil(fretboard.notice, "a dropped note must be stated, not silent")
    }

    func testDronePositionsBelowTheFifthFretNeverHighlight() {
        // A hand-built impossible event (5th string, fret 2) must not render,
        // whatever produced it: the geometry does not have that position.
        let fretboard = FretboardViewModel()
        fretboard.load(document: TablatureDocument(
            tuning: .openG,
            notes: [TablatureNote(id: 0, string: 5, fret: 2, midiNote: 69,
                                  time: 0, duration: 1)],
            duration: 1, secondsPerMeasure: 2, unplayableNoteCount: 0))
        XCTAssertTrue(fretboard.frame(atTime: 0.5).markers.isEmpty)
    }

    func testClearResetsEventsAndClock() {
        let fretboard = FretboardViewModel()
        fretboard.load(document: melodyDocument())
        fretboard.sync(to: 3, isPlaying: true, rate: 1, at: date(3))
        fretboard.clear()
        XCTAssertTrue(fretboard.events.isEmpty)
        XCTAssertEqual(fretboard.clock.position, 0)
        XCTAssertFalse(fretboard.clock.isPlaying)
    }

    // MARK: - Clock

    func testAnchoredClockInterpolatesBetweenPlayerTicks() {
        let fretboard = FretboardViewModel()
        fretboard.load(document: melodyDocument())
        fretboard.sync(to: 2.0, isPlaying: true, rate: 1, at: date(2.0))
        // One display frame after a tick that is itself one frame old: the
        // timeline must sit at 2 + 2/60, not at the stale 2.0.
        let frame = fretboard.frame(at: date(2.0 + 2 * frameSeconds))
        XCTAssertEqual(frame.time, 2.0 + 2 * frameSeconds, accuracy: 1e-9)
    }

    func testClockExtrapolatesAtTheTempoRate() {
        let fretboard = FretboardViewModel()
        fretboard.load(document: melodyDocument())
        // Player at rate 2.0: 1 real second moves the timeline 2 seconds.
        fretboard.sync(to: 1.0, isPlaying: true, rate: 2, at: date(1.0))
        let frame = fretboard.frame(at: date(1.5))
        XCTAssertEqual(frame.time, 2.0, accuracy: 1e-9)
    }

    func testPausedClockFreezesAtTheInterpolatedTime() {
        let fretboard = FretboardViewModel()
        fretboard.sync(to: 2.0, isPlaying: true, rate: 1, at: date(2.0))
        // Pause lands between ticks (the player stopped at ~2.05, publishing a
        // position the last tick already showed): the board freezes at the
        // true point, not the stale tick.
        fretboard.setPlaying(false, at: date(2.05))
        XCTAssertEqual(fretboard.frame(at: date(9)).time, 2.05, accuracy: 1e-9)
        // Resume re-anchors from the frozen point.
        fretboard.setPlaying(true, at: date(9))
        XCTAssertEqual(fretboard.frame(at: date(9.25)).time, 2.30, accuracy: 1e-9)
    }

    func testStoppedClockIgnoresWallTime() {
        let fretboard = FretboardViewModel()
        fretboard.sync(to: 5, isPlaying: false, rate: 1, at: date(0))
        XCTAssertEqual(fretboard.frame(at: date(60)).time, 5, accuracy: 1e-12)
    }

    /// Review rev-20261130-082751-5086 MINOR: pause publishes a position AND
    /// flips liveness, and SwiftUI does not order the two change handlers.
    /// With `setPlaying` idempotent, both arrival orders converge on the
    /// player's published stop point — no visible rewind, either way.
    func testPauseConvergesUnderEitherHandlerOrder() {
        // Order A: the position handler lands first; the liveness handler must
        // be a no-op on an already-paused clock.
        let a = FretboardViewModel()
        a.sync(to: 2.0, isPlaying: true, rate: 1, at: date(2.0))
        a.sync(to: 2.03, isPlaying: false, rate: 1, at: date(2.03))
        a.setPlaying(false, at: date(2.03))
        XCTAssertEqual(a.frame(at: date(5)).time, 2.03, accuracy: 1e-9)

        // Order B: liveness lands first and extrapolates; the published
        // position then corrects to the player's truth. Same final time.
        let b = FretboardViewModel()
        b.sync(to: 2.0, isPlaying: true, rate: 1, at: date(2.0))
        b.setPlaying(false, at: date(2.05))
        b.sync(to: 2.03, isPlaying: false, rate: 1, at: date(2.05))
        XCTAssertEqual(b.frame(at: date(5)).time, 2.03, accuracy: 1e-9)
    }

    /// Review rev-20261130-082751-5086 NIT: a zero-duration expected note was
    /// unhighlightable under the half-open rule; it now spans a frame floor.
    func testZeroDurationExpectedNoteStillHighlightsItsOnsetFrame() {
        let fretboard = FretboardViewModel()
        fretboard.load(expectedNotes: [PlayAlongNote(midiNote: 60, start: 1.0, duration: 0)])
        XCTAssertEqual(fretboard.events.count, 1)
        XCTAssertEqual(positions(fretboard.frame(atTime: 1.0)), ["2:1"],
                       "the onset frame must light")
        XCTAssertFalse(positions(fretboard.frame(atTime: 1.0 + 2 * frameSeconds)).contains("2:1"),
                       "…and it goes out after the frame floor")
    }

    // MARK: - Acceptance criterion

    /// AC: "Highlights match sounding notes within one frame at 120 BPM."
    ///
    /// The scenario is the real one: audio advances continuously, the player
    /// publishes `position` on its 0.1 s tick, and the canvas renders a frame
    /// every 1/60 s. At every display frame the lit set must equal what is
    /// actually sounding at that instant. If the clock stopped interpolating
    /// (returned the tick position), the frames between a note boundary and
    /// the next tick go red — verified by reverting `FretboardClock.time` and
    /// watching this test fail at frame 30 (t = 0.5 s, onset of note 1).
    func testHighlightsMatchSoundingNotesEveryFrameAt120BPM() {
        let document = melodyDocument(beats: 16)   // 8 s of music, 480 frames
        let fretboard = FretboardViewModel()
        fretboard.load(document: document)

        let tick = 0.1   // PlaybackViewModel's progress timer
        let total = document.duration
        fretboard.sync(to: 0, isPlaying: true, rate: 1, at: date(0))

        // Integer-based times: boundaries (multiples of 0.5 s) are exact in
        // both grids, so no test can fail on binary drift.
        let tickCount = Int((total / tick).rounded()) + 1
        let frameCount = Int((total / frameSeconds).rounded()) + 1
        var nowIndex = 1   // the first tick lands one tick after play() at 0
        for frameIndex in 0...frameCount {
            let time = Double(frameIndex) / 60
            // The player's tick fires whenever wall time passes it, publishing
            // the exact audio position (rate 1, ideal player).
            while nowIndex <= tickCount, Double(nowIndex) / 10 <= time + 1e-12 {
                fretboard.sync(to: min(Double(nowIndex) / 10, total),
                               isPlaying: true, rate: 1, at: date(Double(nowIndex) / 10))
                nowIndex += 1
            }
            let lit = positions(fretboard.frame(at: date(time)))
            let sounding = Set(document.activeNotes(at: time).map { "\($0.string):\($0.fret)" })
            XCTAssertEqual(lit, sounding,
                           "frame at \(time) s must light exactly the notes sounding then")
        }
        XCTAssertGreaterThan(frameCount, 400, "the whole tune was walked frame by frame")
    }

    /// The same AC at the note boundaries, where it is decided: a note that
    /// starts on beat n (a whole frame index at 120 BPM / 60 fps) lights on
    /// that frame and not the one before; it goes out on its release frame.
    /// A tick-driven highlight would lag by up to 0.1 s = 6 frames here.
    func testNoteOnsetsAndReleasesLandInsideOneFrame() {
        let document = melodyDocument(beats: 8)
        let fretboard = FretboardViewModel()
        fretboard.load(document: document)
        fretboard.sync(to: 0, isPlaying: true, rate: 1, at: date(0))

        let framesPerBeat = beat * 60   // exactly 30 at 120 BPM
        XCTAssertEqual(framesPerBeat, 30, "the AC grid: one beat is a whole number of frames")
        for (index, note) in document.notes.enumerated() {
            let onsetFrame = Int((note.time * 60).rounded())
            let releaseFrame = Int((note.endTime * 60).rounded())
            let tag = "\(note.string):\(note.fret)"

            if onsetFrame > 0 {
                let justBefore = positions(fretboard.frame(at: date(Double(onsetFrame - 1) / 60)))
                XCTAssertFalse(justBefore.contains(tag),
                               "note \(index) lights before it sounds (frame \(onsetFrame - 1))")
            }

            // Several ticks have fired by now; the anchor is up to 0.1 s stale,
            // the interpolation is what keeps the onset frame exact.
            let onFrame = positions(fretboard.frame(at: date(Double(onsetFrame) / 60)))
            XCTAssertTrue(onFrame.contains(tag),
                          "note \(index) must light on its onset frame \(onsetFrame)")

            let onReleaseMinusOne = positions(fretboard.frame(at: date(Double(releaseFrame - 1) / 60)))
            XCTAssertTrue(onReleaseMinusOne.contains(tag), "still sounding one frame early")
            let onRelease = positions(fretboard.frame(at: date(Double(releaseFrame) / 60)))
            XCTAssertFalse(onRelease.contains(tag), "must go out on the release frame")
        }
    }

    /// Seek while stopped: the highlight for a new position must be published
    /// in the same frame the position arrives — no tick wait, no drift.
    func testSeekWhilePausedUpdatesTheHighlightImmediately() {
        let document = melodyDocument(beats: 8)
        let fretboard = FretboardViewModel()
        fretboard.load(document: document)
        fretboard.sync(to: 0, isPlaying: false, rate: 1, at: date(0))

        // Beat 3's note (0.5 s × 3 = 1.5 s lands mid-note).
        fretboard.sync(to: 1.55, isPlaying: false, rate: 1, at: date(1))
        let expected = Set(document.activeNotes(at: 1.55).map { "\($0.string):\($0.fret)" })
        XCTAssertEqual(positions(fretboard.frame(at: date(1))), expected)
        XCTAssertFalse(expected.isEmpty, "the seek target is mid-note")
        // And it stays put while stopped, however long the wall clock runs.
        XCTAssertEqual(positions(fretboard.frame(at: date(5))), expected)
    }

    /// The tab/fretboard agreement the ban-3pc.1 handoff asked for: at any
    /// time, the lit positions are exactly the tab document's active notes —
    /// one clock, one source, both surfaces.
    func testFretboardAgreesWithTabActiveNotesAtSampledTimes() {
        let document = melodyDocument(beats: 16)
        let fretboard = FretboardViewModel()
        fretboard.load(document: document)
        for step in stride(from: 0.0, through: document.duration, by: 0.0173) {
            XCTAssertEqual(positions(fretboard.frame(atTime: step)),
                           Set(document.activeNotes(at: step).map { "\($0.string):\($0.fret)" }),
                           "tab and fretboard must light the same notes at \(step) s")
        }
    }
}
