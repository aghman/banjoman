import XCTest
import GRDB
@testable import Banjoman

/// Covers the GRDB store: migration v1 schema, idempotence, foreign keys,
/// record mapping and the Application Support location.
final class DatabaseTests: XCTestCase {

    private var tempDirectory: URL!

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BanjomanTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
    }

    private var databaseURL: URL {
        tempDirectory.appendingPathComponent("test.sqlite")
    }

    // MARK: - Migrations

    func testFreshDatabaseAppliesSchemaV1() throws {
        let appDatabase = try AppDatabase.open(at: databaseURL)

        XCTAssertEqual(appDatabase.schemaVersion, AppDatabase.currentSchemaVersion)
        // v2 (ban-02f.4) adds the session's song/lesson links; v3 (ban-9af.6)
        // adds the songs_fts index for library search.
        XCTAssertEqual(appDatabase.schemaVersion, 3)
        XCTAssertEqual(try appDatabase.appliedMigrations(), ["v1", "v2", "v3"])

        let tables = try appDatabase.dbQueue.read { db in
            try String.fetchAll(
                db,
                sql: "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name")
        }
        for table in DatabaseSchema.v1Tables {
            XCTAssertTrue(tables.contains(table), "missing table \(table); found \(tables)")
        }
        // GRDB's own bookkeeping table.
        XCTAssertTrue(tables.contains("grdb_migrations"))
    }

    func testMigrationsAreIdempotent() throws {
        let appDatabase = try AppDatabase.open(at: databaseURL)

        // Seed one row so we can prove re-running migrations preserves data.
        var song = Song(title: "Cripple Creek", importedAt: Date(timeIntervalSince1970: 1_700_000_000))
        try appDatabase.dbQueue.write { db in try song.insert(db) }

        try appDatabase.migrate()
        try appDatabase.migrate()

        XCTAssertEqual(appDatabase.schemaVersion, 3)
        XCTAssertEqual(try appDatabase.appliedMigrations(), ["v1", "v2", "v3"])
        let songCount = try appDatabase.dbQueue.read { db in try Song.fetchCount(db) }
        XCTAssertEqual(songCount, 1)

        // Re-opening the same file must not re-run v1 either.
        let reopened = try AppDatabase.open(at: databaseURL)
        XCTAssertEqual(try reopened.appliedMigrations(), ["v1", "v2", "v3"])
        XCTAssertEqual(reopened.schemaVersion, 3)
    }

    func testInMemoryDatabaseMigrates() throws {
        let appDatabase = try AppDatabase.inMemory()
        XCTAssertEqual(appDatabase.schemaVersion, 3)
        XCTAssertEqual(try appDatabase.appliedMigrations(), ["v1", "v2", "v3"])
    }

    func testDefaultDatabaseURLIsInApplicationSupport() throws {
        let url = try AppDatabase.defaultDatabaseURL()
        XCTAssertEqual(url.lastPathComponent, "Banjoman.sqlite")
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "Banjoman")
        XCTAssertTrue(url.path.contains("Application Support"), "unexpected path \(url.path)")
    }

    func testDatabaseURLDerivationIsPure() {
        let support = URL(fileURLWithPath: "/tmp/support", isDirectory: true)
        let url = AppDatabase.databaseURL(inApplicationSupport: support)
        XCTAssertEqual(url.path, "/tmp/support/Banjoman/Banjoman.sqlite")
    }

    // MARK: - Foreign keys

    func testForeignKeysAreEnforced() throws {
        let appDatabase = try AppDatabase.open(at: databaseURL)

        let foreignKeysOn = try appDatabase.dbQueue.read { db in
            try Bool.fetchOne(db, sql: "PRAGMA foreign_keys")
        }
        XCTAssertEqual(foreignKeysOn, true)

        var orphan = PractiseEntry(sessionId: 9_999)
        XCTAssertThrowsError(try appDatabase.dbQueue.write { db in try orphan.insert(db) }) { error in
            guard let dbError = error as? DatabaseError else {
                return XCTFail("expected DatabaseError, got \(error)")
            }
            XCTAssertTrue(dbError.extendedResultCode == .SQLITE_CONSTRAINT_FOREIGNKEY,
                          "expected foreign key violation, got \(dbError)")
        }
    }

    // MARK: - Records

    func testRecordsRoundTrip() throws {
        let appDatabase = try AppDatabase.open(at: databaseURL)
        let date = Date(timeIntervalSince1970: 1_700_000_000)

        try appDatabase.dbQueue.write { db in
            var song = Song(
                title: "Cripple Creek",
                artist: "Traditional",
                tuning: "Open G",
                difficulty: 2,
                filePath: "Songs/cripple-creek.tef",
                fileFormat: "tef",
                importedAt: date,
                tags: #"["bluegrass","beginner"]"#)
            try song.insert(db)
            XCTAssertNotNil(song.id)

            var lesson = Lesson(
                title: "The Forward Roll",
                module: "rolls",
                sortOrder: 3,
                contentMarkdown: "# Forward roll",
                estMinutes: 15,
                quizJSON: #"[{"question":"What is it?"}]"#)
            try lesson.insert(db)

            var exercise = Exercise(
                lessonId: lesson.id,
                title: "Forward roll at 60 BPM",
                category: "tab",
                sortOrder: 1,
                tabMusicXML: "<score-partwise/>")
            try exercise.insert(db)

            var progress = UserProgress(
                exerciseId: exercise.id,
                lessonId: lesson.id,
                completed: true,
                bestAccuracy: 0.82,
                bestTempo: 84,
                completedAt: date)
            try progress.insert(db)

            var session = PractiseSession(date: date, durationSeconds: 1_800, notes: "Warm-up")
            try session.insert(db)

            var entry = PractiseEntry(
                sessionId: try XCTUnwrap(session.id),
                songId: try XCTUnwrap(song.id),
                exerciseId: try XCTUnwrap(exercise.id),
                accuracy: 0.82,
                tempo: 84,
                durationSeconds: 600)
            try entry.insert(db)
        }

        let songs = try appDatabase.dbQueue.read { db in try Song.fetchAll(db) }
        XCTAssertEqual(songs.count, 1)
        let song = try XCTUnwrap(songs.first)
        XCTAssertEqual(song.title, "Cripple Creek")
        XCTAssertEqual(song.filePath, "Songs/cripple-creek.tef")
        XCTAssertEqual(song.importedAt, date)
        XCTAssertEqual(song.tags, #"["bluegrass","beginner"]"#)

        let lessons = try appDatabase.dbQueue.read { db in try Lesson.fetchAll(db) }
        XCTAssertEqual(lessons.count, 1)
        XCTAssertEqual(lessons.first?.module, "rolls")
        XCTAssertEqual(lessons.first?.sortOrder, 3)

        let exercises = try appDatabase.dbQueue.read { db in try Exercise.fetchAll(db) }
        XCTAssertEqual(exercises.first?.title, "Forward roll at 60 BPM")
        XCTAssertEqual(exercises.first?.lessonId, lessons.first?.id)

        let progressRows = try appDatabase.dbQueue.read { db in try UserProgress.fetchAll(db) }
        XCTAssertEqual(progressRows.count, 1)
        XCTAssertEqual(progressRows.first?.completed, true)
        XCTAssertEqual(try XCTUnwrap(progressRows.first?.bestAccuracy), 0.82, accuracy: 0.0001)

        let sessions = try appDatabase.dbQueue.read { db in try PractiseSession.fetchAll(db) }
        XCTAssertEqual(sessions.first?.durationSeconds, 1_800)

        let entries = try appDatabase.dbQueue.read { db in try PractiseEntry.fetchAll(db) }
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.sessionId, sessions.first?.id)
        XCTAssertEqual(entries.first?.songId, song.id)
        XCTAssertEqual(entries.first?.tempo, 84)
    }

    func testDeletingSessionCascadesEntries() throws {
        let appDatabase = try AppDatabase.open(at: databaseURL)
        let sessionId: Int64 = try appDatabase.dbQueue.write { db in
            var session = PractiseSession(date: Date(timeIntervalSince1970: 1_700_000_000))
            try session.insert(db)
            var entry = PractiseEntry(sessionId: try XCTUnwrap(session.id))
            try entry.insert(db)
            return try XCTUnwrap(session.id)
        }

        try appDatabase.dbQueue.write { db in
            _ = try PractiseSession.deleteOne(db, key: sessionId)
        }

        let remaining = try appDatabase.dbQueue.read { db in try PractiseEntry.fetchCount(db) }
        XCTAssertEqual(remaining, 0)
    }
}
