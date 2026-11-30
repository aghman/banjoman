import Foundation
import GRDB

/// Read/write access to the music library (`songs` table).
///
/// Reads are `async`; writes return the stored record so the caller sees the
/// generated `id`. Titles sort case-insensitively.
struct SongRepository: Sendable {

    /// The store this repository reads and writes.
    let writer: any DatabaseWriter

    init(writer: any DatabaseWriter) {
        self.writer = writer
    }

    init(database: AppDatabase) {
        self.init(writer: database.dbQueue)
    }

    /// Repository over the database opened at launch, or `nil` when bootstrap
    /// failed.
    static func live() -> SongRepository? {
        AppDatabase.live.map { SongRepository(database: $0) }
    }

    // MARK: - Reads

    /// The whole library, sorted by title (case-insensitive).
    func all() async throws -> [Song] {
        try await writer.read { db in try Self.fetchAll(db) }
    }

    func song(id: Int64) async throws -> Song? {
        try await writer.read { db in try Song.fetchOne(db, key: id) }
    }

    /// The song whose media file is `path` (relative to Documents), if any.
    /// Imported files are named after their content hash, so the importer uses
    /// this as its duplicate check.
    func song(withFilePath path: String) async throws -> Song? {
        try await writer.read { db in
            try Song.filter(Column("file_path") == path).fetchOne(db)
        }
    }

    /// Most recently imported songs, newest first.
    func recentlyImported(limit: Int = 5) async throws -> [Song] {
        try await writer.read { db in
            try Song
                .order(Column("imported_at").desc)
                .limit(limit)
                .fetchAll(db)
        }
    }

    /// Songs played most recently, newest first. Never-played songs are
    /// excluded.
    func recentlyPlayed(limit: Int = 5) async throws -> [Song] {
        try await writer.read { db in
            try Song
                .filter(Column("last_played_at") != nil)
                .order(Column("last_played_at").desc)
                .limit(limit)
                .fetchAll(db)
        }
    }

    func count() async throws -> Int {
        try await writer.read { db in try Song.fetchCount(db) }
    }

    // MARK: - Writes

    /// Inserts `song` and returns it with the generated `id`.
    @discardableResult
    func add(_ song: Song) async throws -> Song {
        try await writer.write { db in
            var record = song
            try record.insert(db)
            return record
        }
    }

    /// Inserts when `song.id` is nil, otherwise updates the existing row.
    @discardableResult
    func save(_ song: Song) async throws -> Song {
        try await writer.write { db in
            var record = song
            if record.id == nil {
                try record.insert(db)
            } else {
                try record.update(db)
            }
            return record
        }
    }

    /// Stamps `last_played_at`; returns `false` when the song is gone.
    @discardableResult
    func markPlayed(id: Int64, at date: Date = Date()) async throws -> Bool {
        try await writer.write { db in
            let updated = try Song
                .filter(key: id)
                .updateAll(db, Column("last_played_at").set(to: date))
            return updated > 0
        }
    }

    /// Deletes the song and reports whether a row was removed. Practice entries
    /// referencing it have `song_id` set to NULL (see schema v1).
    @discardableResult
    func delete(id: Int64) async throws -> Bool {
        try await writer.write { db in try Song.deleteOne(db, key: id) }
    }

    // MARK: - Observations

    /// The whole library, sorted by title (case-insensitive).
    func observeAll() -> ValueObservation<ValueReducers.Fetch<[Song]>> {
        ValueObservation.tracking { db in try Self.fetchAll(db) }
    }

    /// Most recently imported songs, newest first.
    func observeRecentlyImported(limit: Int = 5) -> ValueObservation<ValueReducers.Fetch<[Song]>> {
        ValueObservation.tracking { db in
            try Song
                .order(Column("imported_at").desc)
                .limit(limit)
                .fetchAll(db)
        }
    }

    func observeCount() -> ValueObservation<ValueReducers.Fetch<Int>> {
        ValueObservation.tracking { db in try Song.fetchCount(db) }
    }

    // MARK: - Fetch helpers

    private static func fetchAll(_ db: Database) throws -> [Song] {
        try Song
            .order(Column("title").collating(.nocase))
            .fetchAll(db)
    }
}
