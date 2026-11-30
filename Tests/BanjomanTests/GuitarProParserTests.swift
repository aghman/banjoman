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
}
