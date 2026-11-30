import XCTest
@testable import Banjoman

/// The golden `.tef` fixture and helpers shared with `ImportServiceTests`.
///
/// `banjo-openG.tef` is a 935-byte TablEdit 3 file written to the layout
/// TuxGuitar's `tef3/TEInputStream` reads: a 256-byte header, length-prefixed
/// metadata, two 4/4 measures, one 5-string banjo lane in Open G (gDGBD), a
/// rest, a text event, a tempo change and ten notes. It is original content
/// rather than a TablEdit save, so it guards the parser's decoding of that
/// layout (offsets, measure/string arithmetic, component dispatch); the claim
/// that the layout matches what TablEdit writes is backed separately by
/// parsing real TablEdit files — a 48-file snapshot of the `*.tef` files in
/// MuseScore's `src/importexport/tabledit/tests/data` corpus plus a tab from
/// banjohangout — whose note pitches were compared with their reference
/// exports. The byte-order difference of the offset-56 magic ("tbed" in
/// TablEdit-saved files, "debt" in the corpus) is covered by a test instead of
/// by carrying third-party bytes.
enum TefFixtures {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures", isDirectory: true)

    static let banjo = "banjo-openG.tef"

    static func data(_ fileName: String) throws -> Data {
        try Data(contentsOf: directory.appendingPathComponent(fileName))
    }
}

/// Covers the TablEdit 3 parser (ban-9af.5): the header, score metadata,
/// measures, instrument lanes and the note components of the golden fixture,
/// plus the named errors for everything that is not a readable TEF 3 file.
final class TefParserTests: XCTestCase {

    // MARK: - Acceptance: the golden fixture parses its notes

    func testReadsHeaderMeasuresAndTrackFromTheGoldenFixture() throws {
        let data = try TefFixtures.data(TefFixtures.banjo)

        let summary = try TefParser.analyze(data: data, name: TefFixtures.banjo)

        XCTAssertEqual(summary.formatVersion, "3")
        XCTAssertEqual(summary.title, "Banjoman Fixture")
        XCTAssertEqual(summary.artist, "Banjoman Tests")
        XCTAssertEqual(summary.comments, "Synthetic TEF v3 score for BanjomanTests")
        XCTAssertEqual(summary.tempo, 120)
        XCTAssertEqual(summary.measureCount, 2)
        XCTAssertEqual(summary.timeSignature, TefTimeSignature(numerator: 4, denominator: 4))
        XCTAssertEqual(summary.timeSignature.description, "4/4")

        XCTAssertEqual(summary.trackNames, ["Banjo"])
        let banjo = summary.tracks[0]
        XCTAssertEqual(banjo.stringCount, 5)
        XCTAssertEqual(banjo.tuning, [62, 59, 55, 50, 67])
        XCTAssertEqual(banjo.tuningNotes, "D4 B3 G3 D3 G4")
        XCTAssertEqual(banjo.tuningLabel, "Open G")
        XCTAssertEqual(banjo.capo, 0)
        XCTAssertEqual(banjo.midiInstrument, 105)
        XCTAssertFalse(banjo.isPercussion)
    }

    func testParsesEveryNoteComponentOfTheGoldenFixture() throws {
        let summary = try TefParser.analyze(
            data: try TefFixtures.data(TefFixtures.banjo), name: TefFixtures.banjo)

        // The rest, the text event and the tempo change are components too;
        // only the ten notes may reach the note list.
        XCTAssertEqual(summary.noteCount, 10)

        let expected: [(measure: Int, position: Int, string: Int, fret: Int, pitch: Int, duration: String)] = [
            (0, 0, 2, 0, 55, "eighth"),          // G3
            (0, 8, 1, 0, 59, "eighth"),          // B3
            (0, 16, 0, 0, 62, "eighth"),         // D4
            (0, 24, 0, 3, 65, "eighth"),         // F4
            (0, 32, 1, 1, 60, "quarter"),        // C4
            (1, 0, 4, 0, 67, "eighth"),          // G4 drone
            (1, 8, 3, 2, 52, "eighth"),          // E3
            (1, 16, 2, 2, 57, "eighth"),         // A3
            (1, 24, 1, 3, 62, "eighth"),         // D4
            (1, 32, 0, 5, 67, "sixteenth"),      // G4
        ]

        XCTAssertEqual(summary.notes.count, expected.count)
        for (note, want) in zip(summary.notes, expected) {
            XCTAssertEqual(note.measure, want.measure, "measure of \(note)")
            XCTAssertEqual(note.positionInMeasure, want.position, "position of \(note)")
            XCTAssertEqual(note.string, want.string, "string of \(note)")
            XCTAssertEqual(note.fret, want.fret, "fret of \(note)")
            XCTAssertEqual(note.pitch, want.pitch, "pitch of \(note)")
            XCTAssertEqual(note.durationName, want.duration, "duration of \(note)")
            XCTAssertEqual(note.trackIndex, 0)
            XCTAssertFalse(note.isTied)
            XCTAssertFalse(note.isGraceNote)
            XCTAssertNil(note.graceFret)
        }

        // First note: eighth on the third string, open G3.
        let first = summary.notes[0]
        XCTAssertEqual(first.durationCode, 9)
        XCTAssertEqual(first.dynamics, 2)
        XCTAssertEqual(TefTrack.noteName(forMIDI: first.pitch), "G3")
    }

    func testSecondMeasureLocationsFollowTheMeasureBoundary() throws {
        // A 4/4 measure on five strings holds 64 * 5 * 8 = 2560 locations, so
        // measure 2's first note is at 2560 + 0 — the parser must not carry the
        // first measure's offset.
        let summary = try TefParser.analyze(
            data: try TefFixtures.data(TefFixtures.banjo), name: TefFixtures.banjo)

        let drone = summary.notes[5]
        XCTAssertEqual(drone.measure, 1)
        XCTAssertEqual(drone.positionInMeasure, 0)
        XCTAssertEqual(drone.string, 4)
        XCTAssertEqual(TefTrack.noteName(forMIDI: drone.pitch), "G4")
    }

    // MARK: - Library metadata

    func testImportMetadataCarriesScoreInfoAndTuning() throws {
        let summary = try TefParser.analyze(
            data: try TefFixtures.data(TefFixtures.banjo), name: TefFixtures.banjo)

        let metadata = summary.importMetadata(fileName: "whatever.tef")

        XCTAssertEqual(metadata.title, "Banjoman Fixture")
        XCTAssertEqual(metadata.artist, "Banjoman Tests")
        XCTAssertEqual(metadata.tuning, "Open G")
    }

    func testImportMetadataFallsBackToTheFileNameWhenTheScoreIsUntitled() {
        let summary = TefSummary(
            formatVersion: "3", title: "  ", artist: nil, comments: nil, tempo: 100,
            measureCount: 1, timeSignature: .common, tracks: [], notes: [])

        let metadata = summary.importMetadata(fileName: "Earl Scruggs - Foggy Mountain.tef")

        XCTAssertEqual(metadata.title, "Foggy Mountain")
        XCTAssertEqual(metadata.artist, "Earl Scruggs")
        XCTAssertNil(metadata.tuning)
    }

    func testTuningThatMatchesNoPresetFallsBackToNoteNames() {
        let track = TefTrack(
            name: "Tenor", stringCount: 5, tuning: [62, 59, 55, 50, 64],
            capo: 0, midiInstrument: 105, isPercussion: false)

        XCTAssertEqual(track.tuningLabel, "D4 B3 G3 D3 E4")
    }

    // MARK: - Acceptance: unsupported versions fail with a clear error

    func testVersionFourFileThrowsUnsupportedVersion() throws {
        var bytes = [UInt8](try TefFixtures.data(TefFixtures.banjo))
        bytes[3] = 4

        XCTAssertThrowsError(try TefParser.analyze(data: Data(bytes), name: "Newer.tef")) { error in
            guard case TefError.unsupportedVersion(let name, let version) = error else {
                return XCTFail("expected .unsupportedVersion, got \(error)")
            }
            XCTAssertEqual(name, "Newer.tef")
            XCTAssertEqual(version, "4")
            let message = error.localizedDescription
            XCTAssertTrue(message.contains("“Newer.tef” is a TablEdit 4 file"), message)
            XCTAssertTrue(message.contains("Banjoman reads TablEdit 3"), message)
        }
    }

    func testTablEditTwoFileThrowsItsOwnUpgradeError() {
        // The older layout: a 200-byte block of title / author / transcriber
        // text, no version header and no signature.
        var bytes = [UInt8](repeating: 0, count: 400)
        let info = Array("TablEdit Tips\0By: Larry Kuhns\0".utf8)
        bytes[0..<info.count] = info[0...]

        XCTAssertThrowsError(try TefParser.analyze(data: Data(bytes), name: "Old.tef")) { error in
            guard case TefError.tablEditVersionTwo = error else {
                return XCTFail("expected .tablEditVersionTwo, got \(error)")
            }
            XCTAssertTrue(error.localizedDescription.contains("save it again to upgrade"),
                          error.localizedDescription)
        }
    }

    // MARK: - Acceptance: damage never crashes, it names the problem

    func testEmptyFileThrowsMalformed() {
        XCTAssertThrowsError(try TefParser.analyze(data: Data(), name: "Empty.tef")) { error in
            guard case TefError.malformed(_, let detail) = error else {
                return XCTFail("expected .malformed, got \(error)")
            }
            XCTAssertTrue(detail.contains("empty"), detail)
        }
    }

    func testTextFileThrowsNotTablEdit() {
        XCTAssertThrowsError(try TefParser.analyze(data: Data("not a tab".utf8), name: "Notes.tef")) { error in
            guard case TefError.notTablEdit(let name) = error else {
                return XCTFail("expected .notTablEdit, got \(error)")
            }
            XCTAssertEqual(name, "Notes.tef")
            XCTAssertEqual(error.localizedDescription, "“Notes.tef” is not a TablEdit (.tef) file.")
        }
    }

    func testHeaderCutInHalfThrowsMalformed() throws {
        let full = try TefFixtures.data(TefFixtures.banjo)

        XCTAssertThrowsError(try TefParser.analyze(data: full.prefix(200), name: "Cut.tef")) { error in
            guard case TefError.malformed(_, let detail) = error else {
                return XCTFail("expected .malformed, got \(error)")
            }
            XCTAssertTrue(detail.contains("header is truncated"), detail)
        }
    }

    func testFileCutAfterTheHeaderThrowsMalformed() throws {
        let full = try TefFixtures.data(TefFixtures.banjo)

        XCTAssertThrowsError(try TefParser.analyze(data: full.prefix(400), name: "Cut.tef")) { error in
            guard case TefError.malformed(_, let detail) = error else {
                return XCTFail("expected .malformed, got \(error)")
            }
            XCTAssertTrue(detail.contains("unexpected end of file"), detail)
        }
    }

    func testBadFooterIsRefused() throws {
        var bytes = [UInt8](try TefFixtures.data(TefFixtures.banjo))
        bytes[bytes.count - 1] = 0x00

        XCTAssertThrowsError(try TefParser.analyze(data: Data(bytes), name: "Footer.tef")) { error in
            guard case TefError.malformed(_, let detail) = error else {
                return XCTFail("expected .malformed, got \(error)")
            }
            XCTAssertTrue(detail.contains("unexpected footer"), detail)
        }
    }

    func testMagicWithoutTheRestOfTheHeaderIsRefusedByTheRightCase() throws {
        // Keep the "tbed" signature but break the field at offset 202.
        var bytes = [UInt8](try TefFixtures.data(TefFixtures.banjo))
        bytes[202] = 9

        XCTAssertThrowsError(try TefParser.analyze(data: Data(bytes), name: "Odd.tef")) { error in
            guard case TefError.malformed(_, let detail) = error else {
                return XCTFail("expected .malformed, got \(error)")
            }
            XCTAssertTrue(detail.contains("offset 202"), detail)
        }

        // Non-zero bytes 16–23: the header the reference reader requires.
        var second = [UInt8](try TefFixtures.data(TefFixtures.banjo))
        second[19] = 0x7F

        XCTAssertThrowsError(try TefParser.analyze(data: Data(second), name: "Odd.tef")) { error in
            guard case TefError.malformed(_, let detail) = error else {
                return XCTFail("expected .malformed, got \(error)")
            }
            XCTAssertTrue(detail.contains("16–23"), detail)
        }
    }

    func testImpossibleTempoIsRejected() throws {
        var bytes = [UInt8](try TefFixtures.data(TefFixtures.banjo))
        bytes[6] = 0x00
        bytes[7] = 0x00

        XCTAssertThrowsError(try TefParser.analyze(data: Data(bytes), name: "Slow.tef")) { error in
            guard case TefError.malformed(_, let detail) = error else {
                return XCTFail("expected .malformed, got \(error)")
            }
            XCTAssertTrue(detail.contains("implausible tempo"), detail)
        }
    }

    func testOversizedFileIsRefusedBeforeItIsCopied() {
        let oversized = Data(count: TefParser.maximumFileSize + 1)

        XCTAssertThrowsError(try TefParser.analyze(data: oversized, name: "Huge.tef")) { error in
            guard case TefError.malformed(_, let detail) = error else {
                return XCTFail("expected .malformed, got \(error)")
            }
            XCTAssertTrue(detail.contains("too large"), detail)
        }
    }

    func testTruncatedStringLengthIsReportedNotRead() throws {
        // Byte 256 starts the title's 16-bit length; claim more than is there.
        var bytes = [UInt8](try TefFixtures.data(TefFixtures.banjo))
        bytes[256] = 0xFF
        bytes[257] = 0x7F

        XCTAssertThrowsError(try TefParser.analyze(data: Data(bytes), name: "Strings.tef")) { error in
            guard case TefError.malformed(_, let detail) = error else {
                return XCTFail("expected .malformed, got \(error)")
            }
            XCTAssertTrue(detail.contains("string length"), detail)
        }
    }

    // MARK: - Crafted files

    /// Builds minimal TEF 3 bytes for the cases the golden fixture does not
    /// cover: several instrument lanes, a capo, and note attribute bits.
    private enum CraftedTef {
        struct TrackSpec {
            var name: String
            /// Tuning bytes as stored on disk: `96 - pitch - capo`.
            var tuning: [Int]
            var capo: Int = 0
            var instrument: Int = 105
        }

        struct NoteSpec {
            var measure: Int
            /// Position in 1/64 of a whole note.
            var position: Int
            /// String index across every track, in file order.
            var globalString: Int
            var fret: Int
            var tied = false
            /// Grace note fret, carried in component byte 7 bits 0–4.
            var graceFret: Int? = nil
            /// Grace note articulation, component byte 7 bits 5–7.
            var graceEffect = 0
        }

        static func le16(_ value: Int) -> [UInt8] {
            [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)]
        }

        static func le32(_ value: Int) -> [UInt8] {
            let raw = UInt32(bitPattern: Int32(value))
            return [UInt8(raw & 0xFF), UInt8((raw >> 8) & 0xFF),
                    UInt8((raw >> 16) & 0xFF), UInt8((raw >> 24) & 0xFF)]
        }

        static func string(_ text: String) -> [UInt8] {
            let utf8 = Array(text.utf8)
            return le16(utf8.count) + utf8
        }

        static func header(bpm: Int) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: 256)
            bytes[3] = 3
            bytes[6] = UInt8(bpm & 0xFF)
            bytes[7] = UInt8((bpm >> 8) & 0xFF)
            bytes[56...59] = [0x74, 0x62, 0x65, 0x64]
            bytes[202...203] = [4, 0]
            bytes[204] = 4
            bytes[205] = 10
            return bytes
        }

        static func measureBlock() -> [UInt8] {
            var bytes: [UInt8] = [0, 0, 1, 0x30, 4, 4, 2, 0]
            bytes += [UInt8](repeating: 0, count: 24)
            return bytes
        }

        static func trackBlock(_ track: TrackSpec, size: Int) -> [UInt8] {
            var bytes: [UInt8] = [UInt8(track.tuning.count)]
            bytes += [0, 0x0C, 0, 0, 0, 0, 0]
            bytes += [UInt8(track.instrument), 0, 0]          // instrument, two pad bytes
            bytes += [0]                                      // transposition
            bytes += [UInt8(track.capo)]
            bytes += [0]                                      // pad
            bytes += [12]                                     // middle-C offset
            bytes += [1]                                      // clef: treble
            bytes += [0x30]
            bytes += [7, 0, 0]                                // pan, volume, flags
            bytes += track.tuning.map { UInt8($0) }
            bytes += [UInt8](repeating: 0, count: 12 - track.tuning.count)
            var name = Array(track.name.utf8) + [0]
            name += [UInt8](repeating: 0, count: max(0, size - bytes.count - name.count))
            bytes += name
            return bytes
        }

        static func noteComponent(
            _ note: NoteSpec, totalStrings: Int, measureLocations: Int
        ) -> [UInt8] {
            let location = note.measure * measureLocations
                + (note.position * totalStrings + note.globalString) * 8
            var type = 1 + note.fret
            if note.graceFret != nil { type |= 0x40 }
            var bytes = le32(location)
            let graceByte = (note.graceFret ?? 0) | ((note.graceEffect & 0x07) << 5)
            bytes += [UInt8(type), 9, 0, UInt8(graceByte), 0, 0, 0, UInt8(note.tied ? 0x20 : 0)]
            return bytes
        }

        static func make(tracks: [TrackSpec], notes: [NoteSpec]) -> Data {
            var bytes = header(bpm: 120)
            bytes += string("Crafted")
            bytes += string("Banjoman Tests")
            bytes += string("")
            bytes += string("")
            bytes += string("")                               // lyrics

            let measure = measureBlock()
            bytes += le16(measure.count + 4) + le16(1) + [0, 0, 0, 0]
            bytes += measure

            let trackSize = 64
            bytes += le16(trackSize) + le16(tracks.count)
            for track in tracks { bytes += trackBlock(track, size: trackSize) }

            bytes += [32, 1] + [UInt8](repeating: 0, count: 32)
            bytes += [UInt8](repeating: 0, count: 256)

            let totalStrings = tracks.reduce(0) { $0 + $1.tuning.count }
            let measureLocations = 64 * totalStrings * 8 * 4 / 4
            for note in notes {
                bytes += noteComponent(note, totalStrings: totalStrings,
                                       measureLocations: measureLocations)
            }
            bytes += [0xFF, 0xFF, 0xFF, 0xFF]
            return Data(bytes)
        }
    }

    func testMapsNotesAcrossTracksAndTakesTheCapoBackOutOfTheTuning() throws {
        // Two lanes: a banjo with a 2-fret capo (tuning bytes carry the capo)
        // and a guitar. Locations walk the banjo's five strings, then the
        // guitar's six, so the string index has to be re-mapped per track.
        let banjo = CraftedTef.TrackSpec(
            name: "Banjo", tuning: [32, 35, 39, 44, 27], capo: 2, instrument: 105)
        let guitar = CraftedTef.TrackSpec(
            name: "Guitar", tuning: [32, 37, 41, 46, 51, 56], capo: 0, instrument: 25)
        let data = CraftedTef.make(
            tracks: [banjo, guitar],
            notes: [
                CraftedTef.NoteSpec(measure: 0, position: 0, globalString: 2, fret: 3),
                CraftedTef.NoteSpec(measure: 0, position: 8, globalString: 7, fret: 2),
                CraftedTef.NoteSpec(measure: 0, position: 16, globalString: 10, fret: 0),
            ])

        let summary = try TefParser.analyze(data: data, name: "Crafted.tef")

        XCTAssertEqual(summary.trackNames, ["Banjo", "Guitar"])
        // The capo is stored inside the tuning bytes and stripped back out, so
        // the lane still reads as Open G rather than a two-semitone transposition.
        XCTAssertEqual(summary.tracks[0].capo, 2)
        XCTAssertEqual(summary.tracks[0].tuning, [62, 59, 55, 50, 67])
        XCTAssertEqual(summary.tracks[0].tuningLabel, "Open G")
        XCTAssertEqual(summary.tracks[1].tuningLabel, "E4 B3 G3 D3 A2 E2")
        XCTAssertFalse(summary.tracks[1].isPercussion)

        XCTAssertEqual(summary.noteCount, 3)
        XCTAssertEqual(summary.notes[0].trackIndex, 0)
        XCTAssertEqual(summary.notes[0].string, 2)
        XCTAssertEqual(summary.notes[0].pitch, 60)        // G3 + capo 2 + fret 3
        XCTAssertEqual(summary.notes[1].trackIndex, 1)
        XCTAssertEqual(summary.notes[1].string, 2)
        XCTAssertEqual(summary.notes[1].pitch, 57)        // G3 + fret 2
        XCTAssertEqual(summary.notes[2].trackIndex, 1)
        XCTAssertEqual(summary.notes[2].string, 5)
        XCTAssertEqual(summary.notes[2].pitch, 40)        // low E
    }

    func testGraceNoteCarriesItsFretAndEffectFromTheSameComponent() throws {
        // Real files put the grace in the principal note's own component: the
        // type byte keeps the principal fret (0 here) with bit 6 set, and byte
        // 7 holds the grace's fret (2) and effect (1 = hammer-on). TablEdit
        // grace notes are therefore one note with a grace, not two notes.
        let banjo = CraftedTef.TrackSpec(name: "Banjo", tuning: [34, 37, 41, 46, 29], capo: 0)
        let data = CraftedTef.make(
            tracks: [banjo],
            notes: [
                CraftedTef.NoteSpec(measure: 0, position: 0, globalString: 0, fret: 0,
                                    tied: true, graceFret: 2, graceEffect: 1),
            ])

        let summary = try TefParser.analyze(data: data, name: "Crafted.tef")

        XCTAssertEqual(summary.noteCount, 1)
        let note = try XCTUnwrap(summary.notes.first)
        XCTAssertEqual(note.fret, 0)
        XCTAssertEqual(note.pitch, 62)                    // D4 open
        XCTAssertTrue(note.isTied)
        XCTAssertTrue(note.isGraceNote)
        XCTAssertEqual(note.graceFret, 2)
        XCTAssertEqual(note.graceEffect, 1)
        XCTAssertNil(note.pitchShift)
        // The grace's own pitch follows from the same string and capo.
        let gracePitch = summary.tracks[0].tuning[note.string]
            + summary.tracks[0].capo + (note.graceFret ?? 0)
        XCTAssertEqual(gracePitch, 64)                    // E4
    }

    func testTablEditTwoFileCutShortAfterItsTextBlockStillSaysVersionTwo() {
        // 220 bytes: past the 200-byte text block, short of a version 3 header.
        var bytes = [UInt8](repeating: 0, count: 220)
        let info = Array("TablEdit Tips\0By: Larry Kuhns\0".utf8)
        bytes[0..<info.count] = info[0...]

        XCTAssertThrowsError(try TefParser.analyze(data: Data(bytes), name: "Old.tef")) { error in
            guard case TefError.tablEditVersionTwo = error else {
                return XCTFail("expected .tablEditVersionTwo, got \(error)")
            }
        }
    }

    func testAcceptsBothByteOrdersOfTheMagicRealBuildsWrite() throws {
        // TablEdit builds store the offset-56 magic in either order: "tbed" is
        // what the fixture carries (and what TuxGuitar checks), "debt" is what
        // the TablEdit files in MuseScore's tabledit corpus carry. Both are
        // real TablEdit 3 output and both must parse.
        var bytes = [UInt8](try TefFixtures.data(TefFixtures.banjo))
        XCTAssertEqual(Array(bytes[56..<60]), [0x74, 0x62, 0x65, 0x64])   // "tbed"
        bytes[56...59] = [0x64, 0x65, 0x62, 0x74]                          // "debt"

        let summary = try TefParser.analyze(data: Data(bytes), name: "Debt.tef")

        XCTAssertEqual(summary.title, "Banjoman Fixture")
        XCTAssertEqual(summary.noteCount, 10)
        XCTAssertEqual(summary.notes.first?.pitch, 55)
    }

    func testHeaderWithoutEitherMagicIsNotTablEdit() throws {
        var bytes = [UInt8](try TefFixtures.data(TefFixtures.banjo))
        bytes[56...59] = [0x6E, 0x6F, 0x70, 0x65]                          // "nope"

        XCTAssertThrowsError(try TefParser.analyze(data: Data(bytes), name: "Nope.tef")) { error in
            guard case TefError.notTablEdit = error else {
                return XCTFail("expected .notTablEdit, got \(error)")
            }
        }
    }

    func testNoteCountIsCappedSoACraftedFileCannotAllocateWithoutBound() {
        // 12-byte components mean an 8 MiB file can carry ~700k notes; the cap
        // turns that into a named error instead of hundreds of megabytes.
        let banjo = CraftedTef.TrackSpec(name: "Banjo", tuning: [34, 37, 41, 46, 29], capo: 0)
        let notes = (0...TefParser.maximumNotes).map { _ in
            CraftedTef.NoteSpec(measure: 0, position: 0, globalString: 0, fret: 0)
        }
        let data = CraftedTef.make(tracks: [banjo], notes: notes)

        XCTAssertThrowsError(try TefParser.analyze(data: data, name: "Huge.tef")) { error in
            guard case TefError.malformed(_, let detail) = error else {
                return XCTFail("expected .malformed, got \(error)")
            }
            XCTAssertTrue(detail.contains("more than \(TefParser.maximumNotes) notes"), detail)
        }
    }

    // MARK: - Import pipeline

    func testImportingTheTefFixtureRecordsItsScoreInfo() async throws {
        let database = try AppDatabase.inMemory()
        let repository = SongRepository(database: database)
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("BanjomanTefTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: workspace) }
        let documents = workspace.appendingPathComponent("Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        let service = ImportService(
            repository: repository,
            fileStore: LibraryFileStore(documentsDirectory: documents))

        let source = workspace.appendingPathComponent("Track 01.tef")
        try TefFixtures.data(TefFixtures.banjo).write(to: source)

        let song = try await service.importFile(at: source)

        XCTAssertEqual(song.title, "Banjoman Fixture")
        XCTAssertEqual(song.artist, "Banjoman Tests")
        XCTAssertEqual(song.tuning, "Open G")
        XCTAssertEqual(song.fileFormat, "tef")
        let rowCount = try await repository.count()
        XCTAssertEqual(rowCount, 1)
    }

    func testImportingAMalformedTefThrowsAndStoresNothing() async throws {
        let database = try AppDatabase.inMemory()
        let repository = SongRepository(database: database)
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("BanjomanTefTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: workspace) }
        let documents = workspace.appendingPathComponent("Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        let service = ImportService(
            repository: repository,
            fileStore: LibraryFileStore(documentsDirectory: documents))

        let source = workspace.appendingPathComponent("Broken.tef")
        try Data("not a tablEdit file".utf8).write(to: source)

        do {
            try await service.importFile(at: source)
            XCTFail("a malformed .tef must be refused")
        } catch let error as TefError {
            guard case .notTablEdit(let name) = error else {
                return XCTFail("expected .notTablEdit, got \(error)")
            }
            XCTAssertEqual(name, "Broken.tef")
        }

        let rowCount = try await repository.count()
        XCTAssertEqual(rowCount, 0, "a refused file must not leave a songs row")
        let imports = documents.appendingPathComponent("Imports", isDirectory: true)
        let copied = (try? FileManager.default.contentsOfDirectory(atPath: imports.path)) ?? []
        XCTAssertEqual(copied, [], "a refused file must not be copied into the library")
    }
}
