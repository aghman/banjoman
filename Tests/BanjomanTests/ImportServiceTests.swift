import XCTest
@testable import Banjoman

/// Covers the import pipeline (ban-9af.1): format detection, file copy into the
/// library folder, the `songs` row, and duplicate refusal by content hash.
final class ImportServiceTests: XCTestCase {

    private var database: AppDatabase!
    private var repository: SongRepository!
    private var workspace: URL!
    private var store: LibraryFileStore!

    private let fileManager = FileManager.default

    override func setUpWithError() throws {
        database = try AppDatabase.inMemory()
        repository = SongRepository(database: database)

        // Isolated Documents directory — tests must never touch the user's.
        workspace = fileManager.temporaryDirectory
            .appendingPathComponent("BanjomanImportTests-\(UUID().uuidString)", isDirectory: true)
        let documents = workspace.appendingPathComponent("Documents", isDirectory: true)
        try fileManager.createDirectory(at: documents, withIntermediateDirectories: true)
        store = LibraryFileStore(documentsDirectory: documents)
    }

    override func tearDownWithError() throws {
        if let workspace {
            try? fileManager.removeItem(at: workspace)
        }
        database = nil
        repository = nil
        store = nil
    }

    private func makeService() -> ImportService {
        ImportService(repository: repository, fileStore: store, fileManager: fileManager)
    }

    /// Writes a source file next to (not inside) the Documents directory and
    /// returns its URL — the parameter to a drop or file-picker selection.
    @discardableResult
    private func makeSourceFile(name: String, contents: String = "tablature-bytes") throws -> URL {
        try makeSourceFile(name: name, contents: Data(contents.utf8))
    }

    @discardableResult
    private func makeSourceFile(name: String, contents: Data) throws -> URL {
        let url = workspace.appendingPathComponent(name)
        try contents.write(to: url)
        return url
    }

    private func storedFiles() throws -> [String] {
        guard fileManager.fileExists(atPath: store.importsDirectory.path) else { return [] }
        return try fileManager.contentsOfDirectory(atPath: store.importsDirectory.path).sorted()
    }

    // MARK: - Acceptance: a supported drop creates one row and copies the file

    func testImportingSupportedFileCreatesSongRowAndCopiesFile() async throws {
        let source = try makeSourceFile(name: "Cripple Creek.mid", contents: "abc")

        let song = try await makeService().importFile(at: source)

        // One songs row with filename-derived metadata.
        XCTAssertEqual(song.title, "Cripple Creek")
        XCTAssertNil(song.artist)
        XCTAssertNil(song.tuning)
        XCTAssertEqual(song.fileFormat, "mid")
        let rowCount = try await repository.count()
        XCTAssertEqual(rowCount, 1)

        // The file was copied into Documents/Imports under its content hash.
        let hash = ImportService.sha256Hex(of: Data("abc".utf8))
        XCTAssertEqual(song.filePath, "Imports/\(hash).mid")
        let path = try XCTUnwrap(song.filePath)
        let stored = store.url(forRelativePath: path)
        XCTAssertTrue(fileManager.fileExists(atPath: stored.path))
        XCTAssertEqual(try Data(contentsOf: stored), Data("abc".utf8))
        XCTAssertEqual(try storedFiles(), ["\(hash).mid"])

        // And the row is what the library will read back.
        let id = try XCTUnwrap(song.id)
        let reloaded = try await repository.song(id: id)
        XCTAssertEqual(reloaded?.filePath, path)
        XCTAssertEqual(reloaded?.fileFormat, "mid")
    }

    func testImportingEachSupportedExtensionRecordsItsFormat() async throws {
        let service = makeService()
        let cases: [(String, String)] = [
            ("Roll.mid", "mid"),
            ("Roll.MIDI", "mid"),
            ("Roll.musicxml", "musicxml"),
            ("Roll.xml", "musicxml"),
        ]
        for (name, expected) in cases {
            let source = try makeSourceFile(name: name, contents: "bytes-for-\(name)")
            let song = try await service.importFile(at: source)
            XCTAssertEqual(song.fileFormat, expected, "wrong format for \(name)")
        }

        // Guitar Pro files are parsed, so these use real .gp5 bytes — the
        // format is detected from the content, so a `.GPX` name still records
        // "gp5" (ban-9af.4).
        let guitarProCases: [(String, String)] = [
            ("Roll.gp5", GuitarProFixtures.fiveTen),
            ("Roll.GPX", GuitarProFixtures.fiveZero),
        ]
        for (name, fixture) in guitarProCases {
            let source = try makeSourceFile(name: name, contents: try GuitarProFixtures.data(fixture))
            let song = try await service.importFile(at: source)
            XCTAssertEqual(song.fileFormat, "gp5", "wrong format for \(name)")
            XCTAssertEqual(song.title, "Fixture Reel")
        }

        // TablEdit 3 files are parsed too (ban-9af.5), so the .tef case uses
        // real TEF bytes.
        let tefSource = try makeSourceFile(
            name: "Roll.tef", contents: try TefFixtures.data(TefFixtures.banjo))
        let tefSong = try await service.importFile(at: tefSource)
        XCTAssertEqual(tefSong.fileFormat, "tef")
        XCTAssertEqual(tefSong.title, "Banjoman Fixture")

        let rowCount = try await repository.count()
        XCTAssertEqual(rowCount, cases.count + guitarProCases.count + 1)
    }

    // MARK: - Acceptance: duplicates are refused with a clear message

    func testReimportingTheSameFileIsRefusedWithAClearMessage() async throws {
        let service = makeService()
        let source = try makeSourceFile(name: "Cripple Creek.mid")

        try await service.importFile(at: source)

        do {
            try await service.importFile(at: source)
            XCTFail("second import of the same file must be refused")
        } catch let error as ImportError {
            XCTAssertEqual(error, .duplicate(title: "Cripple Creek"))
            XCTAssertEqual(error.localizedDescription, "“Cripple Creek” is already in your library.")
        }

        let rowCount = try await repository.count()
        XCTAssertEqual(rowCount, 1, "duplicate must not add a row")
        XCTAssertEqual(try storedFiles().count, 1, "duplicate must not copy the file twice")
    }

    func testSameContentUnderAnotherFileNameIsRefused() async throws {
        let service = makeService()
        let original = try makeSourceFile(name: "Cripple Creek.mid", contents: "same-bytes")
        let renamed = try makeSourceFile(name: "Cripple Creek (copy).mid", contents: "same-bytes")
        try await service.importFile(at: original)

        do {
            try await service.importFile(at: renamed)
            XCTFail("identical bytes must be refused even under a different name")
        } catch let error as ImportError {
            XCTAssertEqual(error, .duplicate(title: "Cripple Creek"))
        }
        let rowCount = try await repository.count()
        XCTAssertEqual(rowCount, 1)
    }

    func testDifferentContentWithTheSameNameIsImported() async throws {
        let service = makeService()
        let first = try makeSourceFile(name: "Roll.mid", contents: "version-one")
        let second = try makeSourceFile(name: "Roll-2.mid", contents: "version-two")

        let one = try await service.importFile(at: first)
        let two = try await service.importFile(at: second)

        XCTAssertNotEqual(one.filePath, two.filePath)
        let rowCount = try await repository.count()
        XCTAssertEqual(rowCount, 2)
    }

    func testUnsupportedFormatIsRefusedAndNothingIsStored() async throws {
        let source = try makeSourceFile(name: "notes.txt")

        do {
            try await makeService().importFile(at: source)
            XCTFail("a .txt file must be refused")
        } catch let error as ImportError {
            XCTAssertEqual(error, .unsupportedFormat(fileExtension: "txt"))
            let message = try XCTUnwrap(error.errorDescription)
            XCTAssertTrue(message.contains(".tef, .musicxml, .gp5, .gpx, .gp, .mid"), message)
        }

        let rowCount = try await repository.count()
        XCTAssertEqual(rowCount, 0)
        XCTAssertEqual(try storedFiles(), [])
    }

    func testMissingFileIsReportedAsUnreadable() async throws {
        let missing = workspace.appendingPathComponent("Gone.mid")

        do {
            try await makeService().importFile(at: missing)
            XCTFail("a missing file must be refused")
        } catch let error as ImportError {
            guard case .unreadableFile(let name, _) = error else {
                return XCTFail("expected unreadableFile, got \(error)")
            }
            XCTAssertEqual(name, "Gone.mid")
        }
        let rowCount = try await repository.count()
        XCTAssertEqual(rowCount, 0)
    }

    // MARK: - Metadata

    func testArtistAndTitleAreParsedFromTheFileName() async throws {
        let source = try makeSourceFile(name: "Bela Fleck - Big Country.musicxml")

        let song = try await makeService().importFile(at: source)

        XCTAssertEqual(song.artist, "Bela Fleck")
        XCTAssertEqual(song.title, "Big Country")
        XCTAssertEqual(song.fileFormat, "musicxml")
    }

    func testCallerSuppliedMetadataOverridesTheFileName() async throws {
        let source = try makeSourceFile(name: "track01.mid")

        let song = try await makeService().importFile(
            at: source,
            metadata: ImportMetadata(title: "Foggy Mountain Breakdown", artist: "Earl Scruggs", tuning: "Open G"))

        XCTAssertEqual(song.title, "Foggy Mountain Breakdown")
        XCTAssertEqual(song.artist, "Earl Scruggs")
        XCTAssertEqual(song.tuning, "Open G")
    }

    // MARK: - Batch imports

    func testBatchImportReportsImportedDuplicatesAndFailures() async throws {
        let service = makeService()
        let first = try makeSourceFile(name: "First.mid", contents: "first")
        let duplicate = try makeSourceFile(name: "First Again.mid", contents: "first")
        let second = try makeSourceFile(name: "Second.mid", contents: "second")
        let unsupported = try makeSourceFile(name: "notes.txt", contents: "text")
        try await service.importFile(at: first)

        let report = await service.importFiles(at: [duplicate, second, unsupported])

        XCTAssertEqual(report.imported.map(\.song.title), ["Second"])
        XCTAssertEqual(report.duplicates.map(\.existingTitle), ["First"])
        XCTAssertEqual(report.failures.count, 1)
        XCTAssertTrue(report.failures[0].message.contains(".tef, .musicxml, .gp5, .gpx, .gp, .mid"))
        let rowCount = try await repository.count()
        XCTAssertEqual(rowCount, 2)
        XCTAssertEqual(report.summary,
                       "Imported “Second”. Skipped “First” — already in your library. "
                       + "1 file could not be imported: “txt” files cannot be imported. "
                       + "Supported formats: .tef, .musicxml, .gp5, .gpx, .gp, .mid.")
    }

    func testEmptyBatchProducesAnEmptyReport() async throws {
        let report = await makeService().importFiles(at: [])
        XCTAssertTrue(report.isEmpty)
        XCTAssertEqual(report.summary, "No files were imported.")
    }

    // MARK: - View model

    @MainActor
    func testViewModelSurfacesTheDuplicateRefusal() async throws {
        let source = try makeSourceFile(name: "Cripple Creek.mid")
        let model = ImportViewModel(service: makeService())

        await model.importFiles([source])
        XCTAssertFalse(model.isImporting)
        XCTAssertEqual(model.message, "Imported “Cripple Creek”.")
        XCTAssertEqual(model.report?.imported.count, 1)

        await model.importFiles([source])
        XCTAssertFalse(model.isImporting)
        XCTAssertEqual(model.message, "Skipped “Cripple Creek” — already in your library.")
        XCTAssertEqual(model.report?.duplicates.count, 1)
        let rowCount = try await repository.count()
        XCTAssertEqual(rowCount, 1)
    }

    @MainActor
    func testViewModelWithoutDatabaseExplainsWhyImportsAreUnavailable() async throws {
        let model = ImportViewModel(service: nil)

        XCTAssertFalse(model.isAvailable)
        XCTAssertNotNil(model.errorMessage)

        await model.importFiles([workspace.appendingPathComponent("Whatever.mid")])
        XCTAssertFalse(model.isImporting)
        XCTAssertNil(model.message)
        XCTAssertNotNil(model.errorMessage)
    }
}
