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
    ///
    /// `offsetFrames` phases every note off the grids by a whole number of
    /// display frames. Times stay integer-frame-exact (`Double(n)/60` of whole
    /// frame counts), so no walk can fail on binary drift; the offset only
    /// moves boundaries off the player's 0.1 s tick grid, which is what makes
    /// the AC walk a discriminating red-check (ban-x1n).
    private func melodyDocument(beats: Int = 8, offsetFrames: Int = 0) -> TablatureDocument {
        let pitches = [55, 57, 59, 60, 62, 64, 65, 67, 69, 71, 72, 74]
        let framesPerBeat = Int(beat * 60)   // 30 at 120 BPM / 60 fps
        var notes: [TablatureNote] = []
        for index in 0..<beats {
            let midi = pitches[index % pitches.count]
            let position = TablatureFretting.bestPosition(forMIDI: midi, tuning: .openG)!
            notes.append(TablatureNote(
                id: index, string: position.string, fret: position.fret,
                midiNote: midi,
                time: Double(index * framesPerBeat + offsetFrames) / 60, duration: beat))
        }
        return TablatureDocument(
            tuning: .openG, notes: notes,
            duration: Double(beats * framesPerBeat + offsetFrames) / 60,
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

    /// ban-x1n: the notice used to fire only when ALL notes failed fretting.
    /// A partial silent drop is wrong just quieter — it must state the count.
    func testPartialDropSurfacesCountBearingNotice() {
        let fretboard = FretboardViewModel()
        fretboard.load(expectedNotes: [
            PlayAlongNote(midiNote: 60, start: 0, duration: 0.5),    // fits: 2:1
            PlayAlongNote(midiNote: 30, start: 0.5, duration: 0.5),  // below the neck
            PlayAlongNote(midiNote: 67, start: 1.0, duration: 0.5),  // fits: 5th string open
        ])
        XCTAssertEqual(fretboard.events.count, 2, "the frettable notes still light")
        XCTAssertEqual(fretboard.notice, "1 of 3 expected notes do not fit this fretboard.",
                       "a silent partial drop is the defect this closes")
        // Nothing dropped: the notice stays clear (no false alarm on a good run).
        fretboard.load(expectedNotes: [
            PlayAlongNote(midiNote: 60, start: 0, duration: 0.5),
            PlayAlongNote(midiNote: 67, start: 0.5, duration: 0.5),
        ])
        XCTAssertEqual(fretboard.events.count, 2)
        XCTAssertNil(fretboard.notice)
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

    /// ban-x1n: `setTempo` publishes no position, so a clock re-anchored only
    /// by position ticks extrapolates at the OLD rate until the next one, up
    /// to 0.1 s. `setRate` folds the interpolated point into the anchor and
    /// switches the rate on the frame the tempo changes.
    func testTempoChangeMidPlaySwitchesExtrapolationRateWithoutATick() {
        let fretboard = FretboardViewModel()
        fretboard.sync(to: 1.0, isPlaying: true, rate: 1, at: date(1.0))
        // 0.4 s of wall time passes at rate 1 before the tempo change.
        XCTAssertEqual(fretboard.frame(at: date(1.4)).time, 1.4, accuracy: 1e-9)
        fretboard.setRate(2, at: date(1.4))
        // One frame later the timeline moves at 2× from the FOLD POINT (1.4);
        // the old wiring would still read 1× until the next position tick.
        let frame = fretboard.frame(at: date(1.4 + frameSeconds))
        XCTAssertEqual(frame.time, 1.4 + 2 * frameSeconds, accuracy: 1e-9)
        // Idempotent, and survives the next stale tick re-anchoring at the
        // new rate (the position handler passes `playback.tempo`).
        fretboard.setRate(2, at: date(1.45))
        fretboard.sync(to: 1.0, isPlaying: true, rate: 2, at: date(1.5))
        XCTAssertEqual(fretboard.frame(at: date(1.6)).time, 1.2, accuracy: 1e-9)
        // While stopped there is nothing to fold — the rate just waits for
        // the next play, the frozen position untouched. Pausing at 1.7 folds
        // 1.0 + 0.2×2 = 1.4 into the anchor.
        fretboard.setPlaying(false, at: date(1.7))
        fretboard.setRate(0.5, at: date(1.8))
        XCTAssertEqual(fretboard.frame(at: date(3)).time, 1.4, accuracy: 1e-9)
        fretboard.setPlaying(true, at: date(3))
        XCTAssertEqual(fretboard.frame(at: date(4)).time, 1.9, accuracy: 1e-9)
    }

    /// ban-x1n: with a loop armed, the window between the last tick before a
    /// wrap and the wrap itself must not extrapolate past the loop end. The
    /// wrap tick (`tickProgress` publishes the loop start) re-anchors the
    /// clock, so the clamp only holds the gap; clearing the loop releases it.
    func testLoopEndClampsExtrapolationUntilTheWrapTick() {
        let fretboard = FretboardViewModel()
        fretboard.load(document: melodyDocument(beats: 8))
        fretboard.sync(to: 3.4, isPlaying: true, rate: 1, at: date(3.4))
        fretboard.setLoopEnd(3.5)
        // 0.2 s of wall time past the anchor would extrapolate to 3.6; the
        // clamp holds the board at the boundary instead of a phantom note.
        XCTAssertEqual(fretboard.frame(at: date(3.6)).time, 3.5, accuracy: 1e-9)
        // The wrap tick lands the anchor at the loop start; extrapolation
        // resumes from there and the still-armed clamp does not drag it back.
        fretboard.sync(to: 1.5, isPlaying: true, rate: 1, at: date(3.6))
        XCTAssertEqual(fretboard.frame(at: date(3.7)).time, 1.6, accuracy: 1e-9)
        // Disarming releases the clamp.
        fretboard.setLoopEnd(nil)
        fretboard.sync(to: 3.4, isPlaying: true, rate: 1, at: date(4.0))
        XCTAssertEqual(fretboard.frame(at: date(4.2)).time, 3.6, accuracy: 1e-9)
        // A paused clock keeps its position even past an armed boundary — the
        // clamp bounds extrapolation, not the published truth. Pausing at 4.3
        // folds 3.4 + 0.3 = 3.7 (past the 2.0 boundary) and it stays put.
        fretboard.setLoopEnd(2.0)
        fretboard.setPlaying(false, at: date(4.3))
        XCTAssertEqual(fretboard.frame(at: date(9)).time, 3.7, accuracy: 1e-9)
    }

    /// ban-3pc.6 (review rev-20261130-113525-5917 MINOR on ban-x1n): an anchor
    /// sitting EXACTLY on loopEnd must clamp too. The old predicate was
    /// `position < end`, so the three reachable landing paths — `applyRate`/
    /// freeze during the clamp window, pause-resume at the boundary, and a seek
    /// to loopEnd — extrapolated free for up to one tick and could light
    /// phantom post-loop notes. Each path is pinned here, plus the invariant
    /// the clamp must NOT break: an anchor strictly past the boundary is the
    /// player's published truth and is never pulled backwards.
    func testAnchorExactlyAtLoopEndStillClampsExtrapolation() {
        // Path 1: tempo change during the clamp window. `applyRate` freezes
        // first, and the frozen point is the clamped time — exactly end.
        let fretboard = FretboardViewModel()
        fretboard.sync(to: 3.4, isPlaying: true, rate: 1, at: date(3.4))
        fretboard.setLoopEnd(3.5)
        fretboard.setRate(2, at: date(3.6))
        XCTAssertEqual(fretboard.clock.position, 3.5, accuracy: 1e-12,
                       "the fold lands the anchor exactly on the boundary")
        // The new rate must not run free past the boundary before the wrap tick.
        XCTAssertEqual(fretboard.frame(at: date(3.7)).time, 3.5, accuracy: 1e-9)
        for t in stride(from: 3.7, through: 4.19, by: frameSeconds) {
            XCTAssertLessThanOrEqual(fretboard.clock.time(now: date(t)), 3.5 + 1e-12,
                                     "no frame before the wrap tick may exceed loopEnd")
        }
        // The wrap tick re-anchors at the loop start; playback resumes at the
        // new rate and the still-armed boundary does not drag it back.
        fretboard.sync(to: 1.5, isPlaying: true, rate: 2, at: date(4.2))
        XCTAssertEqual(fretboard.frame(at: date(4.3)).time, 1.7, accuracy: 1e-9)

        // Path 2: pause/resume in the clamp window. Pausing at 3.6 folds the
        // clamped 3.5 into the anchor; resuming must hold there, not advance.
        let paused = FretboardViewModel()
        paused.sync(to: 3.4, isPlaying: true, rate: 1, at: date(3.4))
        paused.setLoopEnd(3.5)
        paused.setPlaying(false, at: date(3.6))
        XCTAssertEqual(paused.clock.position, 3.5, accuracy: 1e-12)
        paused.setPlaying(true, at: date(4.0))
        XCTAssertEqual(paused.frame(at: date(4.25)).time, 3.5, accuracy: 1e-9)

        // Path 3: seek (re-anchor while playing) to exactly loopEnd.
        let seeked = FretboardViewModel()
        seeked.setLoopEnd(2.0)
        seeked.sync(to: 2.0, isPlaying: true, rate: 1, at: date(5.0))
        XCTAssertEqual(seeked.frame(at: date(5.5)).time, 2.0, accuracy: 1e-9)

        // Preserved invariant: an anchor strictly PAST the boundary (the
        // player's truth, e.g. a seek or a paused position) never clamps back.
        let past = FretboardViewModel()
        past.setLoopEnd(2.0)
        past.sync(to: 2.4, isPlaying: true, rate: 1, at: date(6.0))
        XCTAssertEqual(past.frame(at: date(6.3)).time, 2.7, accuracy: 1e-9)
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

    /// Replay of the AC walk for any fixture, counting the frames where a
    /// STALE-TICK clock (one that just returns the last published position)
    /// lights the wrong set. This is the fixture's discriminating power,
    /// pinned as a test (ban-x1n): on the grid-aligned default it is zero — a
    /// non-interpolating clock passes that walk, which is exactly the red-check
    /// defect the review flagged — and nonzero once phases sit off the ticks.
    private func staleTickRedFrames(of document: TablatureDocument) -> Int {
        let tick = 0.1
        let total = document.duration
        let tickCount = Int((total / tick).rounded()) + 1
        let frameCount = Int((total / frameSeconds).rounded()) + 1
        var nowIndex = 1
        var lastPublished = 0.0
        var red = 0
        for frameIndex in 0...frameCount {
            let time = Double(frameIndex) / 60
            while nowIndex <= tickCount, Double(nowIndex) / 10 <= time + 1e-12 {
                lastPublished = min(Double(nowIndex) / 10, total)
                nowIndex += 1
            }
            let stale = Set(document.activeNotes(at: lastPublished).map { "\($0.string):\($0.fret)" })
            let sounding = Set(document.activeNotes(at: time).map { "\($0.string):\($0.fret)" })
            if stale != sounding { red += 1 }
        }
        return red
    }

    func testACFixturePhasesOffTheTickGridSoTheRedCheckDiscriminates() {
        XCTAssertEqual(staleTickRedFrames(of: melodyDocument(beats: 16)), 0,
                       "the old grid-aligned fixture cannot fail a stale clock — keep this as the counter-example the offset exists for")
        XCTAssertGreaterThan(staleTickRedFrames(of: melodyDocument(beats: 16, offsetFrames: 3)), 0,
                             "the phased fixture must light the wrong set whenever the clock stops interpolating")
    }

    /// AC: "Highlights match sounding notes within one frame at 120 BPM."
    ///
    /// The scenario is the real one: audio advances continuously, the player
    /// publishes `position` on its 0.1 s tick, and the canvas renders a frame
    /// every 1/60 s. At every display frame the lit set must equal what is
    /// actually sounding at that instant. The fixture is phased 3 frames
    /// (0.05 s) off the tick grid — boundaries land on exact frame times but
    /// on no tick, so the walk fails a clock that stopped interpolating on
    /// 50 frames (counted via `staleTickRedFrames`, and once directly by
    /// reverting `FretboardClock.time` to the stale position) and passes the
    /// interpolating clock with zero.
    func testHighlightsMatchSoundingNotesEveryFrameAt120BPM() {
        let document = melodyDocument(beats: 16, offsetFrames: 3)  // 8.05 s, 484 frames
        let fretboard = FretboardViewModel()
        fretboard.load(document: document)

        let tick = 0.1   // PlaybackViewModel's progress timer
        let total = document.duration
        fretboard.sync(to: 0, isPlaying: true, rate: 1, at: date(0))

        // Integer-based times: boundaries (30n + 3 frames) are exact on the
        // frame grid, so no test can fail on binary drift; they miss the tick
        // grid on purpose — that phase is what makes this walk red-check-capable.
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
