import XCTest
@testable import Banjoman

/// Real `.gp5` fixtures and helpers shared with `ImportServiceTests`.
///
/// The two files in `Fixtures/` are small Guitar Pro 5 files (1639 / 1687
/// bytes) written by PyGuitarPro 0.10.1 from a two-track banjo score — an
/// independent implementation, so the parser is checked against bytes it did
/// not produce. Both were read back by PyGuitarPro before being committed;
/// their contents are asserted in `GuitarProParserTests`.
enum GuitarProFixtures {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures", isDirectory: true)

    static let fiveTen = "banjo-openG-5.10.gp5"
    static let fiveZero = "banjo-openG-5.00.gp5"

    static func data(_ fileName: String) throws -> Data {
        try Data(contentsOf: directory.appendingPathComponent(fileName))
    }
}

/// Covers the Guitar Pro 5 parser (ban-9af.4): the header sections of both
/// 5.00 and 5.10 files, the tuning/label mapping, and the named errors for
/// everything that is not a readable GP5 file.
final class GuitarProParserTests: XCTestCase {

    // MARK: - Acceptance: a GP5 fixture reads its tracks and tempo

    func testReadsScoreInfoMeasuresAndTracksFromA510File() throws {
        let data = try GuitarProFixtures.data(GuitarProFixtures.fiveTen)

        let summary = try GuitarProParser.analyze(data: data, name: GuitarProFixtures.fiveTen)

        XCTAssertEqual(summary.formatVersion, "5.10")
        XCTAssertEqual(summary.title, "Fixture Reel")
        XCTAssertEqual(summary.subtitle, "Backend dev test")
        XCTAssertEqual(summary.artist, "Banjoman Tests")
        XCTAssertEqual(summary.album, "Unit Fixtures")
        XCTAssertEqual(summary.tempo, 96)
        XCTAssertEqual(summary.measureCount, 3)
        XCTAssertEqual(summary.timeSignature, GuitarProTimeSignature(numerator: 4, denominator: 4))
        XCTAssertEqual(summary.timeSignature.description, "4/4")

        XCTAssertEqual(summary.tracks.count, 2)
        XCTAssertEqual(summary.trackNames, ["Banjo", "Scruggs Roll"])

        let banjo = summary.tracks[0]
        XCTAssertEqual(banjo.name, "Banjo")
        XCTAssertTrue(banjo.isBanjo)
        XCTAssertFalse(banjo.isPercussion)
        XCTAssertEqual(banjo.stringCount, 5)
        XCTAssertEqual(banjo.tuning, [62, 59, 55, 50, 67])
        XCTAssertEqual(banjo.fretCount, 22)
        XCTAssertEqual(banjo.capo, 0)
        XCTAssertEqual(banjo.tuningNotes, "D4 B3 G3 D3 G4")
        XCTAssertEqual(banjo.tuningLabel, "Open G")

        let second = summary.tracks[1]
        XCTAssertEqual(second.stringCount, 5)
        XCTAssertFalse(second.isBanjo)
        XCTAssertEqual(second.fretCount, 24)
        XCTAssertEqual(second.tuning, [62, 59, 55, 50, 67])
    }

    func testReadsA500FileThroughTheOlderHeaderLayout() throws {
        let data = try GuitarProFixtures.data(GuitarProFixtures.fiveZero)

        let summary = try GuitarProParser.analyze(data: data, name: GuitarProFixtures.fiveZero)

        // 5.00 has no RSE master effect, no hide-tempo byte and a different
        // per-track RSE block; every one of those offsets must still line up.
        XCTAssertEqual(summary.formatVersion, "5.00")
        XCTAssertEqual(summary.title, "Fixture Reel")
        XCTAssertEqual(summary.artist, "Banjoman Tests")
        XCTAssertEqual(summary.tempo, 96)
        XCTAssertEqual(summary.measureCount, 3)
        XCTAssertEqual(summary.trackNames, ["Banjo", "Scruggs Roll"])
        XCTAssertEqual(summary.tracks[0].tuningLabel, "Open G")
        XCTAssertEqual(summary.tracks[1].fretCount, 24)
    }

    func testFormatIsDetectedFromContentNotExtension() throws {
        // GP5 bytes under a .gpx name still read as Guitar Pro 5.
        let data = try GuitarProFixtures.data(GuitarProFixtures.fiveZero)

        let summary = try GuitarProParser.analyze(data: data, name: "Renamed.gpx")

        XCTAssertEqual(summary.formatVersion, "5.00")
        XCTAssertEqual(summary.title, "Fixture Reel")
    }

    // MARK: - Tuning and library metadata

    func testTuningThatMatchesNoPresetFallsBackToNoteNames() {
        let track = GuitarProTrack(
            name: "Tenor", stringCount: 5, tuning: [62, 59, 55, 50, 64],
            isPercussion: false, isBanjo: true, fretCount: 19, capo: 0)

        XCTAssertEqual(track.tuningLabel, "D4 B3 G3 D3 E4")
    }

    func testTuningPresetMatchIgnoresTheStringOrderOfTheDrone() {
        // Same four strings as Open G, but the drone written first.
        let track = GuitarProTrack(
            name: "Banjo", stringCount: 5, tuning: [67, 62, 59, 55, 50],
            isPercussion: false, isBanjo: true, fretCount: 22, capo: 0)

        XCTAssertEqual(track.tuningLabel, "Open G")
    }

    func testImportMetadataCarriesScoreInfoAndTuning() throws {
        let summary = try GuitarProParser.analyze(
            data: try GuitarProFixtures.data(GuitarProFixtures.fiveTen),
            name: GuitarProFixtures.fiveTen)

        let metadata = summary.importMetadata(fileName: "whatever.gp5")

        XCTAssertEqual(metadata.title, "Fixture Reel")
        XCTAssertEqual(metadata.artist, "Banjoman Tests")
        XCTAssertEqual(metadata.tuning, "Open G")
    }

    func testImportMetadataFallsBackToTheFileNameWhenTheScoreIsUntitled() {
        let summary = GuitarProSummary(
            formatVersion: "5.10", title: "  ", subtitle: nil, artist: nil, album: nil,
            tempo: 120, measureCount: 1, timeSignature: .common,
            tracks: [])

        let metadata = summary.importMetadata(fileName: "Earl Scruggs - Foggy Mountain.gp5")

        XCTAssertEqual(metadata.title, "Foggy Mountain")
        XCTAssertEqual(metadata.artist, "Earl Scruggs")
        XCTAssertNil(metadata.tuning)
    }

    // MARK: - Acceptance: a malformed file fails with a named error

    func testTruncatedFileThrowsMalformedNamingTheFile() throws {
        let full = try GuitarProFixtures.data(GuitarProFixtures.fiveTen)
        // Inside the score information block: a valid header, then nothing.
        let truncated = full.prefix(200)

        XCTAssertThrowsError(try GuitarProParser.analyze(data: Data(truncated), name: "Broken.gp5")) { error in
            guard case GuitarProError.malformed(let name, let detail) = error else {
                return XCTFail("expected .malformed, got \(error)")
            }
            XCTAssertEqual(name, "Broken.gp5")
            XCTAssertTrue(detail.contains("unexpected end of file"), detail)
            let message = error.localizedDescription
            XCTAssertTrue(message.contains("“Broken.gp5” could not be read as Guitar Pro 5"), message)
        }
    }

    func testEmptyFileThrowsMalformed() {
        XCTAssertThrowsError(try GuitarProParser.analyze(data: Data(), name: "Empty.gp5")) { error in
            guard case GuitarProError.malformed = error else {
                return XCTFail("expected .malformed, got \(error)")
            }
        }
    }

    func testNonGuitarProBytesThrowNotGuitarPro() {
        XCTAssertThrowsError(try GuitarProParser.analyze(data: Data("not a tab".utf8), name: "Notes.gp5")) { error in
            guard case GuitarProError.notGuitarPro(let name) = error else {
                return XCTFail("expected .notGuitarPro, got \(error)")
            }
            XCTAssertEqual(name, "Notes.gp5")
            XCTAssertEqual(error.localizedDescription, "“Notes.gp5” is not a Guitar Pro file.")
        }
    }

    func testVersion4FileThrowsUnsupportedVersion() {
        var bytes: [UInt8] = [24]
        bytes.append(contentsOf: Array("FICHIER GUITAR PRO v4.06".utf8))
        bytes.append(contentsOf: [UInt8](repeating: 0, count: 6))   // pad to 30 bytes

        XCTAssertThrowsError(try GuitarProParser.analyze(data: Data(bytes), name: "Old.gp5")) { error in
            guard case GuitarProError.unsupportedVersion(_, let version) = error else {
                return XCTFail("expected .unsupportedVersion, got \(error)")
            }
            XCTAssertEqual(version, "4.06")
            XCTAssertTrue(error.localizedDescription.contains("Guitar Pro 4.06"), error.localizedDescription)
        }
    }

    func testGuitarPro6ContainerThrowsItsOwnError() {
        for magic in ["BCFZ", "BCFS"] {
            var bytes = Array(magic.utf8)
            bytes.append(contentsOf: [UInt8](repeating: 0, count: 64))

            XCTAssertThrowsError(try GuitarProParser.analyze(data: Data(bytes), name: "Song.gpx")) { error in
                guard case GuitarProError.guitarPro6 = error else {
                    return XCTFail("expected .guitarPro6 for \(magic), got \(error)")
                }
                XCTAssertTrue(error.localizedDescription.contains("export it from Guitar Pro as .gp5"),
                              error.localizedDescription)
            }
        }
    }

    func testHeaderWithGarbageAfterAValidTitleThrowsMalformed() throws {
        // A 5.10 header, a plausible title, then an implausible notice count.
        var bytes: [UInt8] = [24]
        bytes.append(contentsOf: Array("FICHIER GUITAR PRO v5.10".utf8))
        bytes.append(contentsOf: [UInt8](repeating: 0, count: 6))
        // Title: int32 total length (1 + 4), then a 4-byte name.
        bytes.append(contentsOf: [5, 0, 0, 0, 4])
        bytes.append(contentsOf: Array("Song".utf8))
        // Remaining info strings as empty, then a huge notice count.
        for _ in 0..<8 { bytes.append(contentsOf: [1, 0, 0, 0, 0]) }
        bytes.append(contentsOf: [0xFF, 0xFF, 0xFF, 0x7F])

        XCTAssertThrowsError(try GuitarProParser.analyze(data: Data(bytes), name: "Weird.gp5")) { error in
            guard case GuitarProError.malformed(_, let detail) = error else {
                return XCTFail("expected .malformed, got \(error)")
            }
            XCTAssertTrue(detail.contains("notice lines"), detail)
        }
    }

    // MARK: - Crafted input

    /// A 5.10 header prefix up to (and including) the tempo field, so tests can
    /// put an impossible value in a field the parser trusts.
    private func headerPrefixThroughTempo(tempo: Int) -> Data {
        func versionHeader(_ version: String) -> [UInt8] {
            var bytes: [UInt8] = [UInt8(version.utf8.count)]
            bytes.append(contentsOf: Array(version.utf8))
            bytes.append(contentsOf: [UInt8](repeating: 0, count: 30 - version.utf8.count))
            return bytes
        }
        func le32(_ value: Int) -> [UInt8] {
            let raw = UInt32(bitPattern: Int32(value))
            return [UInt8(raw & 0xFF), UInt8((raw >> 8) & 0xFF),
                    UInt8((raw >> 16) & 0xFF), UInt8((raw >> 24) & 0xFF)]
        }
        var bytes = versionHeader("FICHIER GUITAR PRO v5.10")
        for _ in 0..<9 { bytes += le32(1) + [0] }          // empty score info strings
        bytes += le32(0)                                    // no notice lines
        bytes += le32(0)                                    // lyric track
        for _ in 0..<5 { bytes += le32(0) + le32(0) }       // five empty lyric lines
        bytes += le32(100) + le32(0)                        // 5.10 RSE master volume
        bytes += [UInt8](repeating: 0, count: 11)           // equaliser
        for _ in 0..<7 { bytes += le32(0) }                 // page setup ints
        bytes += [0, 0]                                     // header/footer bitmask
        for _ in 0..<10 { bytes += le32(1) + [0] }          // page setup strings
        bytes += le32(1) + [0]                              // empty tempo name
        bytes += le32(tempo)                                // the tempo under test
        return Data(bytes)
    }

    func testImpossibleTempoIsRejectedAsMalformed() {
        for tempo in [-1, 0, 5000] {
            XCTAssertThrowsError(
                try GuitarProParser.analyze(data: headerPrefixThroughTempo(tempo: tempo), name: "Crafted.gp5")
            ) { error in
                guard case GuitarProError.malformed(_, let detail) = error else {
                    return XCTFail("expected .malformed for tempo \(tempo), got \(error)")
                }
                XCTAssertTrue(detail.contains("implausible tempo"), detail)
            }
        }
    }

    func testOversizedFileIsRefusedBeforeItIsCopied() {
        let oversized = Data(count: GuitarProParser.maximumFileSize + 1)

        XCTAssertThrowsError(try GuitarProParser.analyze(data: oversized, name: "Huge.gp5")) { error in
            guard case GuitarProError.malformed(_, let detail) = error else {
                return XCTFail("expected .malformed, got \(error)")
            }
            XCTAssertTrue(detail.contains("too large"), detail)
        }
    }

    // MARK: - Crafted scores: percussion tracks and measure-header flags

    /// One track header for `minimalScore`.
    private struct TrackSpec {
        var flags: UInt8
        var name: String
        /// `stringCount` open strings, in the file's order (7 slots on disk).
        var tuning: [Int]
        /// The raw MIDI channel field as stored on disk — Guitar Pro writes it
        /// 1-based, so the drum kit's channel 10 is `10`, not `9`.
        var channel: Int
        var fretCount: Int = 22
        var capo: Int = 0
    }

    private func le16(_ value: Int) -> [UInt8] {
        let raw = UInt16(bitPattern: Int16(value))
        return [UInt8(raw & 0xFF), UInt8((raw >> 8) & 0xFF)]
    }

    private func le32(_ value: Int) -> [UInt8] {
        let raw = UInt32(bitPattern: Int32(value))
        return [UInt8(raw & 0xFF), UInt8((raw >> 8) & 0xFF),
                UInt8((raw >> 16) & 0xFF), UInt8((raw >> 24) & 0xFF)]
    }

    /// An int32 byte count (including the length byte) followed by the bytes.
    private func gpString(_ string: String) -> [UInt8] {
        let utf8 = Array(string.utf8)
        return le32(utf8.count + 1) + [UInt8(utf8.count)] + utf8
    }

    /// A one-byte length followed by `size` NUL-padded bytes (track names).
    private func gpFixedString(_ string: String, size: Int) -> [UInt8] {
        var utf8 = Array(string.utf8.prefix(size))
        let length = utf8.count
        utf8 += [UInt8](repeating: 0, count: size - length)
        return [UInt8(length)] + utf8
    }

    /// A measure header's bytes after its leading flags byte, with the
    /// padding byte (present unless an alternate ending follows) and the
    /// trailing triplet-feel byte: `body` must already include every other
    /// field the flags select, in the order the parser reads them.
    private func measureHeader(flags: UInt8, body: [UInt8]) -> [UInt8] {
        var bytes = [flags] + body
        if flags & 0x10 == 0 { bytes += [0] }   // padding before the triplet feel
        bytes += [0]                            // triplet feel
        return bytes
    }

    /// A minimal 5.10 file: the score-info, tempo and measure/track header
    /// sections only (the parser stops after the track headers, so no note
    /// data is written).
    private func minimalScore(
        tempo: Int = 96,
        measures: [[UInt8]],
        tracks: [TrackSpec]
    ) -> Data {
        var version = Array("FICHIER GUITAR PRO v5.10".utf8)
        version += [UInt8](repeating: 0, count: 30 - version.count)
        var bytes: [UInt8] = [30] + version

        bytes += gpString("Synthetic Score")               // title
        bytes += gpString("")                              // subtitle
        bytes += gpString("Banjoman Tests")                // artist
        bytes += gpString("")                              // album
        for _ in 0..<5 { bytes += gpString("") }           // words, music, copyright, tabbed by, instructions
        bytes += le32(0)                                   // notice lines
        bytes += le32(0)                                   // lyric track
        for _ in 0..<5 { bytes += le32(0) + le32(0) }      // five empty lyric lines
        bytes += le32(100) + le32(0)                       // 5.10 RSE master volume
        bytes += [UInt8](repeating: 0, count: 11)          // equaliser
        for _ in 0..<7 { bytes += le32(0) }                // page setup ints
        bytes += le16(0)                                   // header/footer bitmask
        for _ in 0..<10 { bytes += gpString("") }          // page setup strings
        bytes += gpString("")                              // tempo name
        bytes += le32(tempo)                               // tempo
        bytes += [0]                                       // 5.10 hide tempo
        bytes += [0]                                       // key
        bytes += le32(0)                                   // octave
        bytes += [UInt8](repeating: 0, count: 64 * 12)     // MIDI channels
        bytes += [UInt8](repeating: 0, count: 19 * 2)      // direction marks
        bytes += le32(0)                                   // master reverb
        bytes += le32(measures.count) + le32(tracks.count)

        for (index, header) in measures.enumerated() {
            if index > 0 { bytes += [0] }                  // padding between headers
            bytes += header
        }

        for (index, track) in tracks.enumerated() {
            if index == 0 { bytes += [0] }                 // first track's padding byte
            bytes += [track.flags]
            bytes += gpFixedString(track.name, size: 40)
            bytes += le32(track.tuning.count)              // string count
            var slots = track.tuning
            slots += [Int](repeating: 0, count: 7 - slots.count)
            for note in slots { bytes += le32(note) }
            bytes += le32(0)                               // MIDI port
            bytes += le32(track.channel)                   // MIDI channel
            bytes += le32(0)                               // effect channel
            bytes += le32(track.fretCount) + le32(track.capo)
            bytes += [0, 0, 0, 0]                          // track colour
            bytes += le16(0)                               // notation settings
            bytes += [0, 0]                                // auto-accentuation, MIDI bank
            bytes += [0]                                   // RSE humanize
            for _ in 0..<3 { bytes += le32(0) }            // RSE int32s
            bytes += [UInt8](repeating: 0, count: 12)      // RSE padding
            for _ in 0..<3 { bytes += le32(0) }            // instrument, unknown, sound bank
            bytes += le32(0)                               // 5.10 effect number
            bytes += [0, 0, 0, 0]                          // 3-band equaliser + gain
            bytes += gpString("")                          // effect name
            bytes += gpString("")                          // effect category
        }
        return Data(bytes)
    }

    private let openGTuning = [62, 59, 55, 50, 67]          // D4 B3 G3 D3 G4

    func testDrumsFirstScoreRecordsTheBanjoTuningNotTheDrumKeys() throws {
        // The drum kit is track 1 — Guitar Pro's default order — so its key map
        // must not become the song's tuning.
        let data = minimalScore(
            measures: [measureHeader(flags: 0, body: [])],
            tracks: [
                TrackSpec(flags: 0x01, name: "Drums", tuning: [36, 38, 42, 46, 49, 51], channel: 10, fretCount: 0),
                TrackSpec(flags: 0x04, name: "Banjo", tuning: openGTuning, channel: 1),
            ])

        let summary = try GuitarProParser.analyze(data: data, name: "DrumsFirst.gp5")

        XCTAssertEqual(summary.trackNames, ["Drums", "Banjo"])
        XCTAssertTrue(summary.tracks[0].isPercussion)
        XCTAssertFalse(summary.tracks[1].isPercussion)
        XCTAssertEqual(summary.primaryTrack?.name, "Banjo")
        XCTAssertEqual(summary.importMetadata(fileName: "DrumsFirst.gp5").tuning, "Open G")
    }

    func testPercussionChannelAloneMarksADrumTrack() throws {
        // No flags bit, channel 10 on disk (1-based, so raw 10 = index 9) only.
        let data = minimalScore(
            measures: [measureHeader(flags: 0, body: [])],
            tracks: [
                TrackSpec(flags: 0, name: "Kit", tuning: [36, 38, 42, 46, 49, 51], channel: 10, fretCount: 0),
            ])

        let summary = try GuitarProParser.analyze(data: data, name: "KitOnly.gp5")

        XCTAssertTrue(summary.tracks[0].isPercussion)
        // All-percussion: no tuning is invented for the row.
        XCTAssertNil(summary.importMetadata(fileName: "KitOnly.gp5").tuning)
        XCTAssertEqual(summary.importMetadata(fileName: "KitOnly.gp5").title, "Synthetic Score")
    }

    func testMelodicTrackOnChannelNineIsNotPercussion() throws {
        // The channel is 1-based on disk, so raw 9 is the UI's channel 9 — a
        // melodic track, not the drum kit. Reading the field as 0-based would
        // drop this banjo's tuning from the library row.
        let data = minimalScore(
            measures: [measureHeader(flags: 0, body: [])],
            tracks: [
                TrackSpec(flags: 0x04, name: "Banjo", tuning: openGTuning, channel: 9),
            ])

        let summary = try GuitarProParser.analyze(data: data, name: "ChannelNine.gp5")

        XCTAssertFalse(summary.tracks[0].isPercussion)
        XCTAssertEqual(summary.primaryTrack?.name, "Banjo")
        XCTAssertEqual(summary.importMetadata(fileName: "ChannelNine.gp5").tuning, "Open G")
    }

    func testMeasureHeaderFlagsAreSkippedInFileOrder() throws {
        // Measure 1: 3/4 (numerator + denominator), beam groups, then the
        // padding byte before the triplet feel.
        let first = measureHeader(flags: 0x03, body: [3, 4] + [0, 0, 0, 0])
        // Measure 2: 6/4, repeat close, marker, key change, alternate ending,
        // beam groups (numerator is set, so the flag also asks for them) — and
        // the alternate-ending branch that omits the padding byte.
        let second = measureHeader(
            flags: 0x01 | 0x08 | 0x20 | 0x40 | 0x10,
            body: [6, 2] + gpString("A") + [0, 0, 0, 0] + [255, 0, 1] + [0, 0, 0, 0])
        let data = minimalScore(
            measures: [first, second],
            tracks: [TrackSpec(flags: 0x04, name: "Banjo", tuning: openGTuning, channel: 1)])

        let summary = try GuitarProParser.analyze(data: data, name: "Flags.gp5")

        XCTAssertEqual(summary.measureCount, 2)
        XCTAssertEqual(summary.timeSignature, GuitarProTimeSignature(numerator: 3, denominator: 4))
        XCTAssertEqual(summary.tracks[0].tuningLabel, "Open G")
    }

    func testPresetMatchRequiresTheBanjoStringCount() {
        // The pitch set of Open G plus a duplicate low D — a 6-string guitar.
        // A set comparison would call this "Open G"; a count-aware one must not.
        let guitar = GuitarProTrack(
            name: "Guitar", stringCount: 6, tuning: [50, 62, 59, 55, 50, 67],
            isPercussion: false, isBanjo: false, fretCount: 22, capo: 0)

        XCTAssertEqual(guitar.tuningLabel, "D3 D4 B3 G3 D3 G4")
    }

    // MARK: - Import pipeline

    func testImportingAGuitarProFixtureRecordsItsScoreInfo() async throws {
        let database = try AppDatabase.inMemory()
        let repository = SongRepository(database: database)
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("BanjomanGPTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: workspace) }
        let documents = workspace.appendingPathComponent("Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        let store = LibraryFileStore(documentsDirectory: documents)
        let service = ImportService(repository: repository, fileStore: store)

        let source = workspace.appendingPathComponent("Track 01.gp5")
        try GuitarProFixtures.data(GuitarProFixtures.fiveTen).write(to: source)

        let song = try await service.importFile(at: source)

        XCTAssertEqual(song.title, "Fixture Reel")
        XCTAssertEqual(song.artist, "Banjoman Tests")
        XCTAssertEqual(song.tuning, "Open G")
        XCTAssertEqual(song.fileFormat, "gp5")
        let rowCount = try await repository.count()
        XCTAssertEqual(rowCount, 1)
    }

    func testImportingAMalformedGuitarProFileThrowsAndStoresNothing() async throws {
        let database = try AppDatabase.inMemory()
        let repository = SongRepository(database: database)
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("BanjomanGPTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: workspace) }
        let documents = workspace.appendingPathComponent("Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        let store = LibraryFileStore(documentsDirectory: documents)
        let service = ImportService(repository: repository, fileStore: store)

        let source = workspace.appendingPathComponent("Broken.gp5")
        try Data("not a guitar pro file".utf8).write(to: source)

        do {
            try await service.importFile(at: source)
            XCTFail("a malformed .gp5 must be refused")
        } catch let error as GuitarProError {
            guard case .notGuitarPro(let name) = error else {
                return XCTFail("expected .notGuitarPro, got \(error)")
            }
            XCTAssertEqual(name, "Broken.gp5")
        }

        let rowCount = try await repository.count()
        XCTAssertEqual(rowCount, 0, "a refused file must not leave a songs row")
        let imports = documents.appendingPathComponent("Imports", isDirectory: true)
        let copied = (try? FileManager.default.contentsOfDirectory(atPath: imports.path)) ?? []
        XCTAssertEqual(copied, [], "a refused file must not be copied into the library")
    }

    func testGuitarPro7FilesAreAcceptedAndRefusedWithTheExportHint() async throws {
        // `.gp` used to be turned away as an unsupported extension, so the
        // named "export it as .gp5" error could never reach a real GP7 file.
        XCTAssertEqual(ImportFormat.detect(fileExtension: "gp"), .guitarPro)
        XCTAssertEqual(ImportFormat.detect(fileExtension: "GP"), .guitarPro)

        let database = try AppDatabase.inMemory()
        let repository = SongRepository(database: database)
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("BanjomanGPTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: workspace) }
        let documents = workspace.appendingPathComponent("Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        let service = ImportService(
            repository: repository,
            fileStore: LibraryFileStore(documentsDirectory: documents))

        // Guitar Pro 7 wraps its score in a zip.
        let gp7 = workspace.appendingPathComponent("Modern.gp")
        var zip: [UInt8] = [0x50, 0x4B, 0x03, 0x04]
        zip += [UInt8](repeating: 0, count: 60)
        try Data(zip).write(to: gp7)

        do {
            try await service.importFile(at: gp7)
            XCTFail("a Guitar Pro 7 file must be refused")
        } catch let error as GuitarProError {
            guard case .guitarPro6(let name) = error else {
                return XCTFail("expected .guitarPro6, got \(error)")
            }
            XCTAssertEqual(name, "Modern.gp")
            XCTAssertTrue(error.localizedDescription.contains("export it from Guitar Pro as .gp5"),
                          error.localizedDescription)
        }
        let rowCount = try await repository.count()
        XCTAssertEqual(rowCount, 0)

        // The extension is not what decides: real GP5 bytes named `.gp` import.
        let legacy = workspace.appendingPathComponent("Legacy.gp")
        try GuitarProFixtures.data(GuitarProFixtures.fiveTen).write(to: legacy)
        let song = try await service.importFile(at: legacy)
        XCTAssertEqual(song.fileFormat, "gp5")
        XCTAssertEqual(song.title, "Fixture Reel")
    }
}
