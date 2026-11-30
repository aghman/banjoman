import AudioToolbox
import AVFoundation
import SwiftUI
import XCTest
@testable import Banjoman

/// Covers tablature rendering (ban-3pc.1).
///
/// Acceptance criterion: an imported MIDI renders a scrolling tab, and the
/// scroll follows a seek. Tested at three levels, because each can break on its
/// own:
///
///   1. fretting — MIDI pitch → (string, fret) on a 5-string banjo
///   2. scroll   — pure geometry: playhead time → window origin → glyph x
///   3. wiring   — the real hosted view moving its scroll when the shared
///                 player seeks (the only proof the view is connected)
///
/// Fixtures are written by `MusicSequence` itself, so the tests exercise the
/// same CoreAudio reader the app uses rather than a hand-rolled encoder.
final class TablatureTests: XCTestCase {

    private var workspace: URL!
    private let fileManager = FileManager.default

    override func setUpWithError() throws {
        workspace = fileManager.temporaryDirectory
            .appendingPathComponent("BanjomanTab-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(
            at: workspace.appendingPathComponent("Imports/songs", isDirectory: true),
            withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let workspace { try? fileManager.removeItem(at: workspace) }
    }

    // MARK: - Fixtures

    /// A Standard MIDI File: `notes` as quarter notes at `tempo` BPM starting
    /// at beat 0, so note *n* sounds at `n * (60/tempo)` seconds. When
    /// `secondTempo` is given, a further tempo event is written at
    /// `secondTempoBeat`, for tests that need a multi-tempo file.
    private func writeMIDI(
        notes: [UInt8],
        tempo: Double = 120,
        secondTempo: Double? = nil,
        secondTempoBeat: MusicTimeStamp = 4,
        to relativePath: String
    ) throws -> URL {
        var sequence: MusicSequence?
        XCTAssertEqual(NewMusicSequence(&sequence), noErr)
        let sequenceValue = try XCTUnwrap(sequence)
        defer { DisposeMusicSequence(sequenceValue) }

        var tempoTrack: MusicTrack?
        XCTAssertEqual(MusicSequenceGetTempoTrack(sequenceValue, &tempoTrack), noErr)
        if let tempoTrack {
            XCTAssertEqual(MusicTrackNewExtendedTempoEvent(tempoTrack, 0, tempo), noErr)
            if let secondTempo {
                XCTAssertEqual(MusicTrackNewExtendedTempoEvent(
                    tempoTrack, secondTempoBeat, secondTempo), noErr)
            }
        }

        var trackRef: MusicTrack?
        XCTAssertEqual(MusicSequenceNewTrack(sequenceValue, &trackRef), noErr)
        let track = try XCTUnwrap(trackRef)
        for (index, note) in notes.enumerated() {
            var message = MIDINoteMessage(
                channel: 0, note: note, velocity: 100, releaseVelocity: 0, duration: 0.9)
            XCTAssertEqual(
                MusicTrackNewMIDINoteEvent(track, MusicTimeStamp(index), &message), noErr)
        }

        var created: Unmanaged<CFData>?
        XCTAssertEqual(
            MusicSequenceFileCreateData(
                sequenceValue,
                MusicSequenceFileTypeID(rawValue: 0x6D696469)!, // 'midi'
                MusicSequenceFileFlags(rawValue: 1),            // erase existing
                0,
                &created),
            noErr)
        let data = try XCTUnwrap(created).takeRetainedValue() as Data

        let url = workspace.appendingPathComponent(relativePath)
        try data.write(to: url)
        return url
    }

    private func relativePath(of url: URL) -> String {
        url.path.replacingOccurrences(of: workspace.path + "/", with: "")
    }

    private func track(filePath: String, id: Int64? = nil, type: Track.FileType = .midi) -> Track {
        Track(id: id, title: "Tab Test", filePath: filePath, fileType: type)
    }

    /// Melody inside the banjo's range: D4 G4 A4 C5 D5.
    private let melody: [UInt8] = [62, 67, 69, 72, 74]

    /// 24 quarter notes at 120 BPM: 12 s of music, long enough that a
    /// 300-point viewport (2.5 s at 120 pt/s) actually has somewhere to scroll
    /// to. A five note tune fits inside the window, which would make the scroll
    /// assertions vacuous.
    private var longMelody: [UInt8] {
        (0..<24).map { UInt8(55 + ($0 * 3) % 12) }
    }

    private func assertApprox(
        _ actual: [Double],
        _ expected: [Double],
        accuracy: Double = 0.001,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(actual.count, expected.count, "\(actual) vs \(expected)",
                       file: file, line: line)
        for (index, pair) in zip(actual, expected).enumerated() {
            XCTAssertEqual(pair.0, pair.1, accuracy: accuracy, "index \(index)",
                           file: file, line: line)
        }
    }

    @MainActor
    private func waitUntilDocumentLoads(
        _ model: TablatureViewModel,
        timeout: TimeInterval = 5,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while model.document == nil {
            if Date() >= deadline {
                XCTFail("tab never loaded: \(model.errorMessage ?? "no error")",
                        file: file, line: line)
                return
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    // MARK: - Fretting

    func testOpenGStringPitches() {
        // gDGBD: 5th G4, 4th D3, 3rd G3, 2nd B3, 1st D4.
        let open = Tuning.openG.strings.map { TablatureFretting.openMIDINote(of: $0) }
        XCTAssertEqual(open, [67, 50, 55, 59, 62])
    }

    func testPitchClassParsesAccidentals() {
        XCTAssertEqual(TablatureFretting.pitchClass(of: "C"), 0)
        XCTAssertEqual(TablatureFretting.pitchClass(of: "F#"), 6)
        XCTAssertEqual(TablatureFretting.pitchClass(of: "Bb"), 10)
        XCTAssertEqual(TablatureFretting.pitchClass(of: "b"), 11)
        XCTAssertNil(TablatureFretting.pitchClass(of: "H"))
    }

    func testOpenStringsFretZeroOnTheirOwnString() throws {
        let pairs: [(midi: Int, string: Int)] = [(67, 5), (50, 4), (55, 3), (59, 2), (62, 1)]
        for pair in pairs {
            let position = try XCTUnwrap(
                TablatureFretting.bestPosition(forMIDI: pair.midi, tuning: .openG),
                "MIDI \(pair.midi) must be playable")
            XCTAssertEqual(position.string, pair.string, "MIDI \(pair.midi)")
            XCTAssertEqual(position.fret, 0, "MIDI \(pair.midi) is an open string")
        }
    }

    /// The 5th string is the short drone: its nut sits at the 5th-fret
    /// position, so frets 1–4 do not exist on it. A#4 (70) would be "5th
    /// string, 3rd fret" on a guitar; on a banjo it must land elsewhere.
    func testDroneStringNeverUsesFretsOneThroughFour() throws {
        for midi in [68, 69, 70, 71] {
            let positions = TablatureFretting.positions(forMIDI: midi, tuning: .openG)
            XCTAssertFalse(positions.isEmpty, "MIDI \(midi) is playable somewhere")
            for position in positions where position.string == TablatureDocument.droneString {
                XCTAssertFalse(
                    (1...4).contains(position.fret),
                    "MIDI \(midi) must not be fretted at \(position.fret) on the drone string")
            }
        }
        // A4 (69) is reachable, and it is the 1st string at the 7th fret.
        let a4 = try XCTUnwrap(TablatureFretting.bestPosition(forMIDI: 69, tuning: .openG))
        XCTAssertEqual(a4.string, 1)
        XCTAssertEqual(a4.fret, 7)
    }

    /// The drone penalty keeps melody on the long strings, and only hands a
    /// note to the 5th string once the 1st has run past the last fret.
    func testDroneStringIsFrettedOnlyWhenTheLongStringsRunOut() throws {
        for (midi, expected) in [(72, [1, 10]), (74, [1, 12]), (84, [1, 22])] {
            let position = try XCTUnwrap(
                TablatureFretting.bestPosition(forMIDI: midi, tuning: .openG))
            XCTAssertEqual([position.string, position.fret], expected, "MIDI \(midi)")
        }
        // E6 (88) is 26 frets up the 1st string: only the drone can reach it.
        let high = try XCTUnwrap(TablatureFretting.bestPosition(forMIDI: 88, tuning: .openG))
        XCTAssertEqual(high.string, TablatureDocument.droneString)
        XCTAssertGreaterThanOrEqual(high.fret, TablatureDocument.droneFirstFret)
    }

    func testNotesBelowAndAboveRangeHaveNoPosition() {
        XCTAssertNil(TablatureFretting.bestPosition(forMIDI: 36, tuning: .openG),
                     "D2 is below the 4th string's open D3")
        XCTAssertNil(TablatureFretting.bestPosition(forMIDI: 100, tuning: .openG),
                     "E7 is past the last fret on every string")
    }

    func testEveryTuningPresetFretsItsOwnOpenStrings() {
        for tuning in Tuning.presets {
            for banjoString in tuning.strings {
                let midi = TablatureFretting.openMIDINote(of: banjoString)
                let position = midi.flatMap {
                    TablatureFretting.bestPosition(forMIDI: $0, tuning: tuning)
                }
                XCTAssertNotNil(position, "\(tuning.name) string \(banjoString.number)")
                XCTAssertEqual(position?.fret, 0, "\(tuning.name) string \(banjoString.number)")
                XCTAssertEqual(position?.string, banjoString.number, "\(tuning.name)")
            }
        }
    }

    // MARK: - Document build

    func testBuilderSortsAndFretsNotes() {
        let notes = [
            PlayAlongNote(midiNote: 67, start: 0.5, duration: 0.4),
            PlayAlongNote(midiNote: 62, start: 0, duration: 0.4),
        ]
        let document = TablatureBuilder.document(from: notes, tuning: .openG, tempo: 120)

        XCTAssertEqual(document.notes.count, 2)
        assertApprox(document.notes.map(\.time), [0, 0.5])
        XCTAssertEqual(document.notes.map { "\($0.string):\($0.fret)" }, ["1:0", "5:0"],
                       "notes are in performance order, fretted to the tuning")
        XCTAssertEqual(document.unplayableNoteCount, 0)
        XCTAssertEqual(document.secondsPerMeasure, 2, accuracy: 0.0001, "4 beats at 120 BPM")
        XCTAssertEqual(document.notes.map(\.id), [0, 1], "ids are the document indices")
    }

    func testBuilderCountsUnplayableNotesInsteadOfGuessing() {
        let notes = [
            PlayAlongNote(midiNote: 40, start: 0, duration: 0.5),   // below range
            PlayAlongNote(midiNote: 62, start: 1, duration: 0.5),   // fine
        ]
        let document = TablatureBuilder.document(from: notes, tuning: .openG, tempo: 120)
        XCTAssertEqual(document.notes.count, 1)
        XCTAssertEqual(document.unplayableNoteCount, 1)
        XCTAssertEqual(document.notes.first?.midiNote, 62)
    }

    /// Two notes sounding together cannot share a string, even when the same
    /// string would be the cheapest position for both.
    func testSimultaneousNotesGetDifferentStrings() {
        let notes = [
            PlayAlongNote(midiNote: 62, start: 0, duration: 0.5),   // wants string 1, fret 0
            PlayAlongNote(midiNote: 74, start: 0, duration: 0.5),   // would want string 1, fret 12
        ]
        let document = TablatureBuilder.document(from: notes, tuning: .openG, tempo: 120)
        XCTAssertEqual(document.notes.count, 2)
        XCTAssertEqual(document.notes[0].string, 1, "the first note takes its cheapest position")
        XCTAssertNotEqual(document.notes[1].string, document.notes[0].string,
                          "the chord cannot double up on one string")
    }

    func testSequentialNotesMayReuseAString() {
        let notes = [
            PlayAlongNote(midiNote: 62, start: 0, duration: 0.4),
            PlayAlongNote(midiNote: 74, start: 1, duration: 0.4),
        ]
        let document = TablatureBuilder.document(from: notes, tuning: .openG, tempo: 120)
        XCTAssertEqual(document.notes.map(\.string), [1, 1],
                       "notes that do not overlap may both use the 1st string")
    }

    func testDurationCoversTheLastNote() {
        let notes = [PlayAlongNote(midiNote: 62, start: 3, duration: 0.5)]
        let document = TablatureBuilder.document(
            from: notes, tuning: .openG, tempo: 120, duration: 1)
        XCTAssertEqual(document.duration, 3.5, accuracy: 0.0001,
                       "a claimed duration shorter than the music loses")
    }

    func testZeroTempoFallsBackToTheCoreAudioDefault() {
        let notes = [PlayAlongNote(midiNote: 62, start: 0, duration: 0.5)]
        let document = TablatureBuilder.document(from: notes, tuning: .openG, tempo: 0)
        XCTAssertEqual(document.secondsPerMeasure, 2, accuracy: 0.0001, "120 BPM")
    }

    /// Round-4 security MAJOR: the tempo a file states is data, not a licence
    /// to size per-frame work. A MIDI set-tempo event of usPQN = 1 means
    /// 60,000,000 BPM; unclamped, a bar is 4 microseconds long and
    /// `measureMarks` walks tens of millions of entries on the main actor
    /// every frame. Spacing must clamp to the plausible range instead.
    func testAbsurdFileTempoIsClampedToPlausibleBarSpacing() {
        let notes = (0..<8).map {
            PlayAlongNote(midiNote: 62, start: Double($0) * 0.5, duration: 0.4)
        }
        let fastest = TablatureBuilder.document(
            from: notes, tuning: .openG, tempo: 60_000_000, duration: 250)
        XCTAssertEqual(fastest.secondsPerMeasure, 0.48, accuracy: 0.0001,
                       "60M BPM clamps to maximumTempo (500 BPM), not 4 µs bars")
        XCTAssertEqual(fastest.measureMarks.count, 520,
                       "250 s of music is 520 bar lines, not 62.5 million")

        let slowest = TablatureBuilder.document(
            from: notes, tuning: .openG, tempo: 1e-9, duration: 250)
        XCTAssertEqual(slowest.secondsPerMeasure, 12, accuracy: 0.0001,
                       "a sub-audible tempo clamps up to minimumTempo (20 BPM)")
    }

    /// The other file-controlled factor: a document with an outlandish
    /// duration still emits at most `maximumMeasureMarks` bar lines, so one
    /// frame costs O(cap) whatever the bytes claim.
    func testMeasureMarksCountIsCapped() {
        let document = TablatureBuilder.document(
            from: [PlayAlongNote(midiNote: 62, start: 0, duration: 0.5)],
            tuning: .openG,
            tempo: TablatureBuilder.maximumTempo,
            duration: 10_000_000)
        XCTAssertEqual(document.measureMarks.count, TablatureDocument.maximumMeasureMarks)
    }

    /// Six voices, five strings: the surplus is counted, never printed as a
    /// second note on a string that is already sounding.
    func testChordWithMoreVoicesThanStringsIsCountedNotDoubleBooked() {
        let voices: [UInt8] = [50, 55, 59, 62, 67, 74]   // D3 G3 B3 D4 G4 D5
        let notes = voices.map { PlayAlongNote(midiNote: Int($0), start: 0, duration: 0.5) }
        let document = TablatureBuilder.document(from: notes, tuning: .openG, tempo: 120)

        XCTAssertEqual(document.notes.count, TablatureBuilder.stringCount,
                       "at most one note per string may sound")
        XCTAssertEqual(Set(document.notes.map(\.string)).count, document.notes.count,
                       "no two voices share a string")
        XCTAssertEqual(document.unplayableNoteCount, voices.count - TablatureBuilder.stringCount)
    }

    /// A file past the tab reader's ceiling is refused before its bytes are
    /// read, and the error says so. Written sparse, so the test costs no disk.
    @MainActor
    func testOversizedFileIsRefusedBeforeReading() throws {
        let url = workspace.appendingPathComponent("huge.mid")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        handle.seek(toFileOffset: UInt64(TablatureBuilder.maximumFileSize))
        handle.write(Data([0]))

        XCTAssertThrowsError(try TablatureDocument.midi(fileAt: url)) { error in
            XCTAssertTrue(error is TablatureError, "got \(error)")
            XCTAssertTrue(error.localizedDescription.contains("too large"),
                          error.localizedDescription)
        }
    }

    // MARK: - Scroll geometry

    func testScrollOriginStartsAtZeroAndGrowsMonotonically() {
        let scroll = TablatureScroll()
        let viewport = 4.0, duration = 40.0
        var last = -1.0
        for time in stride(from: 0.0, through: 30.0, by: 0.5) {
            let origin = scroll.origin(forTime: time, viewportSeconds: viewport, duration: duration)
            XCTAssertGreaterThanOrEqual(origin, 0, "never scrolls before the start")
            XCTAssertLessThanOrEqual(origin, duration - viewport, "never scrolls past the end")
            XCTAssertGreaterThanOrEqual(origin, last, "seeking forward never rewinds the tab")
            last = origin
        }
        XCTAssertEqual(scroll.origin(forTime: 0, viewportSeconds: viewport, duration: duration), 0)
    }

    func testScrollStaysPutWhenTheTuneFitsTheWindow() {
        let scroll = TablatureScroll()
        XCTAssertEqual(
            scroll.origin(forTime: 1.5, viewportSeconds: 10, duration: 4), 0,
            "a short tune needs no scroll at all")
    }

    /// The property the acceptance criterion names: a seek moves the window.
    func testScrollFollowsSeek() throws {
        let scroll = TablatureScroll(anchor: 0.25)
        let layout = TablatureLayout(pixelsPerSecond: 100, stringLabelGutter: 0)
        let viewport = 600.0
        let document = TablatureDocument(
            tuning: .openG,
            notes: [TablatureNote(id: 0, string: 1, fret: 0, midiNote: 62,
                                  time: 0, duration: 1)],
            duration: 30,
            secondsPerMeasure: 2,
            unplayableNoteCount: 0)

        let early = scroll.frame(for: document, time: 0, viewportWidth: viewport, layout: layout)
        let late = scroll.frame(for: document, time: 6, viewportWidth: viewport, layout: layout)

        XCTAssertGreaterThan(late.originSeconds, early.originSeconds,
                             "six seconds later the window has moved")
        assertApprox([late.originSeconds - early.originSeconds], [4.5])
        // Past the anchor the window tracks the playhead 1:1.
        assertApprox([late.playheadX], [0.25 * viewport])
        assertApprox([early.playheadX], [0])
    }

    func testGlyphsShiftLeftAsThePlayheadAdvances() {
        let notes = (0..<10).map {
            PlayAlongNote(midiNote: 62, start: Double($0) * 0.5, duration: 0.4)
        }
        let document = TablatureBuilder.document(from: notes, tuning: .openG, tempo: 120)
        let scroll = TablatureScroll()
        let layout = TablatureLayout(pixelsPerSecond: 100, stringLabelGutter: 20)

        let first = scroll.frame(for: document, time: 0, viewportWidth: 300, layout: layout)
        let later = scroll.frame(for: document, time: 3, viewportWidth: 300, layout: layout)
        XCTAssertFalse(first.glyphs.isEmpty, "a tune renders fret numbers")
        XCTAssertFalse(later.glyphs.isEmpty)
        XCTAssertEqual(first.stringLines.count, 5, "five-string tab")
        XCTAssertEqual(first.stringLines.first ?? -1, 0, "top line is the 5th string")

        // Follow the same notes by id: as the playhead advances the staff
        // scrolls left, so each surviving note moves toward x = 0.
        let laterByID = Dictionary(uniqueKeysWithValues: later.glyphs.map { ($0.id, $0) })
        var shared = 0
        for glyph in first.glyphs {
            guard let moved = laterByID[glyph.id] else { continue }
            shared += 1
            XCTAssertLessThan(moved.x, glyph.x,
                              "note \(glyph.id) scrolled left: \(glyph.x) -> \(moved.x)")
        }
        XCTAssertGreaterThan(shared, 0, "the two frames must overlap enough to compare")
    }

    func testSoundingGlyphIsHighlighted() {
        let notes = [PlayAlongNote(midiNote: 62, start: 1, duration: 2)]
        let document = TablatureBuilder.document(from: notes, tuning: .openG, tempo: 120)
        let scroll = TablatureScroll()
        let layout = TablatureLayout(pixelsPerSecond: 100)

        let inside = scroll.frame(for: document, time: 2, viewportWidth: 400, layout: layout)
        let outside = scroll.frame(for: document, time: 5.5, viewportWidth: 400, layout: layout)
        XCTAssertTrue(inside.glyphs.first?.isSounding ?? false)
        XCTAssertFalse(outside.glyphs.first?.isSounding ?? true,
                       "a note that has stopped sounding is not highlighted")
    }

    /// The short drone line is geometry, not just a drawing choice: it must
    /// begin inside the staff, past the string-label gutter.
    func testDroneLineStartsInsideTheStaff() {
        let layout = TablatureLayout(stringSpacing: 20)
        let document = TablatureDocument(
            tuning: .openG,
            notes: [TablatureNote(id: 0, string: 1, fret: 0, midiNote: 62,
                                  time: 0, duration: 1)],
            duration: 10,
            secondsPerMeasure: 2,
            unplayableNoteCount: 0)
        let frame = TablatureScroll().frame(
            for: document, time: 0, viewportWidth: 400, layout: layout)

        XCTAssertEqual(frame.droneStartX, layout.stringLabelGutter + layout.droneStartInset,
                       accuracy: 0.0001)
        XCTAssertGreaterThan(frame.droneStartX, layout.stringLabelGutter,
                             "the 5th string must not start at the nut")
        XCTAssertEqual(frame.stringLines.count, 5, "the drone line is one of five, not an overlay")
    }

    /// A resize changes how much music fits the window, so the same playhead
    /// must land at a different origin — the case `.onChange(of: width)` exists
    /// to cover.
    func testNarrowerViewportChangesTheAnchor() {
        let scroll = TablatureScroll(anchor: 0.25)
        let wide = scroll.origin(forTime: 6, viewportSeconds: 600 / 120, duration: 30)
        let narrow = scroll.origin(forTime: 6, viewportSeconds: 240 / 120, duration: 30)
        XCTAssertEqual(wide, 4.75, accuracy: 0.0001)
        XCTAssertEqual(narrow, 5.5, accuracy: 0.0001,
                       "a narrower window puts less music ahead of the playhead")
        XCTAssertNotEqual(wide, narrow)
    }

    func testLayoutMapsStringsTopToBottom() {
        let layout = TablatureLayout(stringSpacing: 20)
        XCTAssertEqual(layout.y(forString: 5), 0, "the drone string is the top line")
        XCTAssertEqual(layout.y(forString: 1), 80)
        XCTAssertEqual(layout.seconds(forWidth: 600), 5, accuracy: 0.0001, "120 pt/s by default")
        XCTAssertEqual(layout.x(forTime: -3), 0, "negative time clamps to the start")
        XCTAssertEqual(layout.width(duration: 4), 26 + 480, accuracy: 0.0001)
    }

    func testMeasureMarksFollowTheTempo() {
        let notes = (0..<8).map {
            PlayAlongNote(midiNote: 62, start: Double($0) * 0.5, duration: 0.4)
        }
        let document = TablatureBuilder.document(from: notes, tuning: .openG, tempo: 120)
        // 2 s bars across ~4 s of music.
        XCTAssertEqual(document.secondsPerMeasure, 2, accuracy: 0.0001)
        XCTAssertFalse(document.measureMarks.isEmpty, "bar lines are drawn")
        for mark in document.measureMarks {
            XCTAssertEqual(mark.truncatingRemainder(dividingBy: 2), 0, accuracy: 0.0001,
                           "every bar line lands on a bar boundary")
        }
    }

    /// End-to-end regression for the round-4 finding on the untrusted path:
    /// a real Standard MIDI File whose FIRST tempo event is the crafted
    /// 60,000,000 BPM (usPQN = 1) and whose normal 120 BPM arrives at beat 1,
    /// so the music stays musical while `initialTempo` is absurd — exactly
    /// what the reviewer described. Parsed through the same CoreAudio reader
    /// the app uses; before the clamp this document carried ~500,000 bar
    /// lines recomputed per frame.
    func testTwoTempoMIDIFileStaysBounded() throws {
        let url = try writeMIDI(
            notes: [60, 62, 64, 67],
            tempo: 60_000_000,
            secondTempo: 120,
            secondTempoBeat: 1,
            to: "two-tempos.mid")
        let document = try TablatureDocument.midi(
            data: try Data(contentsOf: url), name: "two-tempos.mid", tuning: .openG)

        XCTAssertEqual(document.notes.count, 4, "the notes still fret normally")
        XCTAssertGreaterThan(document.duration, 1,
                             "the later tempo keeps the file musically timed")
        XCTAssertEqual(document.secondsPerMeasure, 0.48, accuracy: 0.0001,
                       "the absurd first tempo never reaches the layout")
        XCTAssertLessThanOrEqual(
            document.measureMarks.count, TablatureDocument.maximumMeasureMarks,
            "bar lines stay bounded whatever the file claims")
    }

    // MARK: - Real MIDI file

    func testImportedMIDIRendersTab() throws {
        let url = try writeMIDI(notes: melody, to: "melody.mid")
        let data = try Data(contentsOf: url)
        let document = try TablatureDocument.midi(data: data, name: "melody.mid", tuning: .openG)

        XCTAssertEqual(document.notes.count, melody.count)
        XCTAssertGreaterThan(document.duration, 0)
        XCTAssertEqual(document.unplayableNoteCount, 0)
        // Quarter notes at 120 BPM sit 0.5 s apart on the playback timeline.
        assertApprox(document.notes.map(\.time), [0, 0.5, 1.0, 1.5, 2.0])
        // gDGBD fretting of D4 G4 A4 C5 D5.
        XCTAssertEqual(document.notes.map { "\($0.string):\($0.fret)" },
                       ["1:0", "5:0", "1:7", "1:10", "1:12"])
    }

    func testActiveNotesHighlightTheSoundingNote() throws {
        let url = try writeMIDI(notes: melody, to: "melody.mid")
        let document = try TablatureDocument.midi(
            data: Data(contentsOf: url), name: "melody.mid", tuning: .openG)

        XCTAssertEqual(document.activeNotes(at: 0.2).count, 1, "first note is sounding")
        XCTAssertEqual(document.activeNotes(at: 0.2).first?.string, 1)
        XCTAssertTrue(document.activeNotes(at: 2.9).isEmpty, "the tune has ended")
    }

    func testUnreadableBytesThrowRatherThanYieldEmptyTab() {
        XCTAssertThrowsError(
            try TablatureDocument.midi(data: Data([0x00, 0x01, 0x02]), name: "junk.mid"))
    }

    // MARK: - View model

    @MainActor
    func testViewModelBuildsTabForAnImportedTrack() async throws {
        let url = try writeMIDI(notes: longMelody, to: "Imports/songs/boil.mid")
        let model = TablatureViewModel(documentsDirectory: workspace)

        await model.load(track: track(filePath: relativePath(of: url), id: 7))

        let document = try XCTUnwrap(model.document)
        XCTAssertEqual(document.notes.count, longMelody.count)
        XCTAssertEqual(model.loadedTrackID, 7)
        XCTAssertNil(model.errorMessage)
        XCTAssertNil(model.notice)
        XCTAssertEqual(model.scrollOrigin, 0, "a fresh tune starts at the left of the roll")

        // Seek through the model exactly as the view does on a transport scrub.
        model.sync(to: 6.0, viewportWidth: 300)
        let scrolled = model.scrollOrigin
        XCTAssertGreaterThan(scrolled, 0, "seeking forward scrolls the tab")

        model.sync(to: 2.0, viewportWidth: 300)
        XCTAssertLessThan(model.scrollOrigin, scrolled, "seeking back rewinds the tab")

        let frame = model.currentFrame()
        XCTAssertEqual(frame.stringLines.count, 5)
        XCTAssertFalse(frame.glyphs.isEmpty, "the scrolled frame still has fret numbers")
    }

    /// The scroll the model reports is the scroll the renderer draws — one
    /// code path, so a test on `scrollOrigin` is a statement about pixels.
    @MainActor
    func testReportedScrollMatchesRenderedFrame() async throws {
        let url = try writeMIDI(notes: longMelody, to: "Imports/songs/frame.mid")
        let model = TablatureViewModel(documentsDirectory: workspace)
        await model.load(track: track(filePath: relativePath(of: url)))

        model.sync(to: 5.0, viewportWidth: 360)
        let frame = model.currentFrame()
        XCTAssertEqual(
            frame.originSeconds, model.scrollOrigin, accuracy: 0.0001,
            "the frame is drawn from the model's scroll, not a second calculation")
        XCTAssertEqual(
            frame.playheadX,
            model.layout.stringLabelGutter + model.layout.x(forTime: 5.0)
                - model.layout.x(forTime: model.scrollOrigin),
            accuracy: 0.0001)
    }

    @MainActor
    func testFreezingFollowStopsTheWindowFromMoving() async throws {
        let url = try writeMIDI(notes: longMelody, to: "Imports/songs/freeze.mid")
        let model = TablatureViewModel(documentsDirectory: workspace)
        await model.load(track: track(filePath: relativePath(of: url)))
        let width = 300.0

        model.sync(to: 2.0, viewportWidth: width)
        let parked = model.scrollOrigin
        XCTAssertGreaterThan(parked, 0)

        model.setFollowing(false)
        model.sync(to: 8.0, viewportWidth: width)
        XCTAssertEqual(model.scrollOrigin, parked, accuracy: 0.0001,
                       "a parked window stays parked while the tune plays")
        XCTAssertFalse(model.isFollowing)

        model.setFollowing(true)
        XCTAssertGreaterThan(model.scrollOrigin, parked, "re-enabling recentres on the playhead")
    }

    @MainActor
    func testNonMIDITrackShowsANeutralNoticeNotAnError() async {
        let model = TablatureViewModel(documentsDirectory: workspace)
        await model.load(track: track(
            filePath: "Imports/songs/salty.gp5", type: .guitarPro5))

        XCTAssertNil(model.document, "no note-event path exists for Guitar Pro yet")
        XCTAssertNil(model.errorMessage, "an unsupported format is not a failure")
        XCTAssertNotNil(model.notice)
        XCTAssertTrue(model.notice?.contains("GP5") == true,
                      "the notice names the format: \(model.notice ?? "nil")")
    }

    @MainActor
    func testMissingFileReportsAnError() async {
        let model = TablatureViewModel(documentsDirectory: workspace)
        await model.load(track: track(filePath: "Imports/songs/absent.mid"))

        XCTAssertNil(model.document)
        let message = model.errorMessage
        XCTAssertNotNil(message, "a file that cannot be read is a real error")
        XCTAssertTrue(message?.contains("Tab could not be read") == true, message ?? "nil")
        XCTAssertNil(model.notice, "this one IS an error, not a neutral notice")
    }

    @MainActor
    func testClearDropsTheDocument() async throws {
        let url = try writeMIDI(notes: melody, to: "Imports/songs/clear.mid")
        let model = TablatureViewModel(documentsDirectory: workspace)
        await model.load(track: track(filePath: relativePath(of: url), id: 3))
        XCTAssertNotNil(model.document)

        model.clear()
        XCTAssertNil(model.document)
        XCTAssertNil(model.loadedTrackID)
        XCTAssertEqual(model.scrollOrigin, 0)
        XCTAssertNil(model.notice)
    }

    @MainActor
    func testTuningChangeRefretsTheSameFile() async throws {
        // A4 C5: Open G puts A4 on the 2nd string (fret 1... no: B3+10); Double C
        // has a C4 open string, so the C notes land on fret 0 there. The two
        // tunings must therefore produce different fretting for this melody.
        let url = try writeMIDI(notes: [60, 62, 67], to: "Imports/songs/tune.mid")
        let model = TablatureViewModel(documentsDirectory: workspace)
        await model.load(track: track(filePath: relativePath(of: url)))

        let openG = try XCTUnwrap(model.document).notes.map { "\($0.string):\($0.fret)" }
        XCTAssertEqual(openG, ["2:1", "1:0", "5:0"])

        model.tuning = .doubleC
        for _ in 0..<100 where model.document?.tuning.name != "Double C" {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let doubleC = try XCTUnwrap(model.document)
        XCTAssertEqual(doubleC.tuning.name, "Double C")
        XCTAssertEqual(doubleC.notes.map { "\($0.string):\($0.fret)" }, ["2:0", "1:0", "5:0"],
                       "cCGCD puts C4 on the open 2nd string")
        XCTAssertNotEqual(doubleC.notes.map { "\($0.string):\($0.fret)" }, openG)
    }

    /// The newest request owns the staff, whichever parse finishes first.
    ///
    /// A slow tune followed by a fast one used to be able to publish the stale
    /// document last. `loadToken` is what prevents that, so this asserts the
    /// end state rather than a timing race.
    @MainActor
    func testNewerLoadWinsEvenWhenTheOlderParseIsSlow() async throws {
        let longPath = "Imports/songs/long.mid"
        let big = try writeMIDI(
            notes: (0..<1500).map { UInt8(55 + $0 % 12) }, to: longPath)
        let small = try writeMIDI(notes: melody, to: "Imports/songs/small.mid")
        let model = TablatureViewModel(documentsDirectory: workspace)

        let slow = Task {
            await model.load(track: track(filePath: relativePath(of: big), id: 1))
        }
        // Yield long enough for the slow parse to be in flight.
        try await Task.sleep(nanoseconds: 1_000_000)
        let quick = Task {
            await model.load(track: track(filePath: relativePath(of: small), id: 2))
        }
        await slow.value
        await quick.value

        let document = try XCTUnwrap(model.document)
        XCTAssertEqual(document.notes.count, melody.count,
                       "the newest request owns the staff")
        XCTAssertEqual(model.loadedTrackID, 2)
        XCTAssertFalse(model.isLoading)
    }

    /// Stopping while a parse is in flight leaves no staff behind.
    @MainActor
    func testClearWhileParsingLeavesNoDocument() async throws {
        let url = try writeMIDI(notes: longMelody, to: "Imports/songs/stale.mid")
        let model = TablatureViewModel(documentsDirectory: workspace)

        let loading = Task {
            await model.load(track: track(filePath: relativePath(of: url), id: 5))
        }
        try await Task.sleep(nanoseconds: 1_000_000)
        model.clear()
        await loading.value

        XCTAssertNil(model.document, "a stopped player shows no tab")
        XCTAssertNil(model.loadedTrackID)
        XCTAssertFalse(model.isLoading, "clear owns the flag even if the load returns late")
    }

    /// A scrub that lands while the file is still parsing must not be thrown
    /// away when the document arrives: the tab shows where the player is, not
    /// the top of the roll.
    @MainActor
    func testScrollResyncsToThePlayheadAfterALateParse() async throws {
        let url = try writeMIDI(notes: longMelody, to: "Imports/songs/late.mid")
        let model = TablatureViewModel(documentsDirectory: workspace)

        model.sync(to: 6, viewportWidth: 300)   // scrub before anything is loaded
        XCTAssertEqual(model.scrollOrigin, 0, "no document yet, nothing to scroll")

        await model.load(track: track(filePath: relativePath(of: url)))

        XCTAssertGreaterThan(model.scrollOrigin, 0,
                             "the late document must land at the live playhead")
        XCTAssertEqual(model.currentFrame().originSeconds, model.scrollOrigin, accuracy: 0.0001,
                       "and the drawn frame agrees with it")
    }

    /// Switching from a MIDI row to an unrenderable one while the parse is in
    /// flight must leave a notice and no staff, not the old tune's document.
    @MainActor
    func testSwitchingToANonMIDIRetiresAnInFlightParse() async throws {
        let url = try writeMIDI(
            notes: (0..<1500).map { UInt8(55 + $0 % 12) }, to: "Imports/songs/slow.mid")
        let model = TablatureViewModel(documentsDirectory: workspace)

        let loading = Task {
            await model.load(track: track(filePath: relativePath(of: url), id: 1))
        }
        try await Task.sleep(nanoseconds: 1_000_000)
        await model.load(track: track(
            filePath: "Imports/songs/salty.gp5", id: 2, type: .guitarPro5))
        await loading.value

        XCTAssertNil(model.document, "the stale MIDI parse must not publish")
        XCTAssertNotNil(model.notice)
        XCTAssertEqual(model.loadedTrackID, 2)
    }

    /// A newer selection replaces the older tab rather than stacking on it.
    @MainActor
    func testLoadingANewTrackReplacesThePreviousDocument() async throws {
        let short = try writeMIDI(notes: melody, to: "Imports/songs/one.mid")
        let long = try writeMIDI(notes: longMelody, to: "Imports/songs/two.mid")
        let model = TablatureViewModel(documentsDirectory: workspace)

        await model.load(track: track(filePath: relativePath(of: short), id: 1))
        let firstCount = try XCTUnwrap(model.document).notes.count
        XCTAssertEqual(firstCount, melody.count)

        await model.load(track: track(filePath: relativePath(of: long), id: 2))
        let second = try XCTUnwrap(model.document)
        XCTAssertEqual(second.notes.count, longMelody.count, "the newest track wins")
        XCTAssertEqual(model.loadedTrackID, 2)
    }

    /// A stored path that walks out of the library folder is refused instead of
    /// opened — defense in depth for a hand-edited or synced `songs` row.
    @MainActor
    func testPathOutsideDocumentsIsRefused() async {
        let model = TablatureViewModel(documentsDirectory: workspace)
        await model.load(track: track(filePath: "../../../etc/hosts", id: 66))

        XCTAssertNil(model.document, "the tab reader must not leave the library folder")
        let message = model.errorMessage
        XCTAssertNotNil(message)
        XCTAssertTrue(message?.contains("not inside the library folder") == true, message ?? "nil")
    }

    /// Round-4 security MINOR: a stored path can be lexically inside
    /// Documents and still be a symlink pointing out of it, so the
    /// containment check runs after symlink resolution, not after `..`
    /// folding alone.
    @MainActor
    func testSymlinkEscapingDocumentsIsRefused() async throws {
        let outside = try writeMIDI(notes: [62], to: "../leaky-real.mid")
        addTeardownBlock { try? FileManager.default.removeItem(at: outside) }
        let link = workspace.appendingPathComponent("Imports/songs/leaky.mid")
        try fileManager.createSymbolicLink(at: link, withDestinationURL: outside)

        let model = TablatureViewModel(documentsDirectory: workspace)
        await model.load(track: track(filePath: "Imports/songs/leaky.mid", id: 67))

        XCTAssertNil(model.document, "following a symlink out of the library is still an escape")
        XCTAssertTrue(model.errorMessage?.contains("not inside the library folder") == true,
                      model.errorMessage ?? "nil")
    }

    // MARK: - Player integration

    @MainActor
    func testPlaybackLoadPopulatesTab() async throws {
        let url = try writeMIDI(notes: longMelody, to: "Imports/songs/player.mid")
        let playback = PlaybackViewModel(documentsDirectory: workspace)
        let tab = playback.tablature

        await playback.load(track: track(filePath: relativePath(of: url), id: 11))
        try await waitUntilDocumentLoads(tab)

        XCTAssertEqual(tab.document?.notes.count, longMelody.count, "the loaded tune renders tab")
        XCTAssertEqual(tab.loadedTrackID, 11)
        XCTAssertEqual(tab.scrollOrigin, 0)
        XCTAssertNil(tab.errorMessage)

        // AC: scroll follows seek, driven only through the shared player model.
        playback.seek(to: 1.0)
        tab.sync(to: playback.position, viewportWidth: 300)
        let afterSeek = tab.scrollOrigin
        XCTAssertGreaterThan(afterSeek, 0, "a forward seek scrolls the tab")

        playback.seek(to: 0.0)
        tab.sync(to: playback.position, viewportWidth: 300)
        XCTAssertLessThan(tab.scrollOrigin, afterSeek, "a backward seek rewinds the tab")

        playback.stop()
        XCTAssertNil(tab.document, "stopping clears the staff")
    }

    @MainActor
    func testPlaybackOfANonMIDIRowDoesNotDisturbTheTabModel() async {
        let playback = PlaybackViewModel(documentsDirectory: workspace)
        await playback.load(track: track(
            filePath: "Imports/songs/missing.gp5", type: .guitarPro5))
        XCTAssertNil(playback.tablature.document)
        XCTAssertNil(playback.tablature.errorMessage)
    }

    // MARK: - Theme and view state

    /// Project convention: view state lives in the app-owned models.
    @MainActor
    func testTablatureViewHoldsNoState() {
        let view = TablatureView(
            tablature: TablatureViewModel(documentsDirectory: workspace),
            playback: PlaybackViewModel(documentsDirectory: workspace))
        let stored = Mirror(reflecting: view).children.compactMap(\.label)
        XCTAssertEqual(stored, ["tablature", "playback"],
                       "TablatureView must not hold view-local state")
    }

    func testThemeUsesTheAppPalette() {
        // Values from ARCHITECTURE.md "Color Palette": the tab must read as the
        // rest of the app, not as a third-party widget.
        let theme = TablatureTheme.dark
        XCTAssertEqual(theme.playhead.description, Color(hex: "F5A623").description)
        XCTAssertEqual(theme.panel.description, Color(hex: "2A2A2A").description)
        XCTAssertEqual(theme.background.description, Color(hex: "1E1E1E").description)
        XCTAssertEqual(theme.activeGlyph.description, Color(hex: "F5A623").description)
    }
}
