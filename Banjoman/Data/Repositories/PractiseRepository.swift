import Foundation
import GRDB

/// Read/write access to the practice log (`practise_sessions` +
/// `practise_entries`).
///
/// Sessions are the log's calendar rows — one per sitting, newest first — and
/// optionally name the song (`song_id`) or lesson (`lesson_id`) they were about
/// (schema v2). Entries are the finer-grained record of what was practised
/// inside a session (song, exercise, accuracy, tempo) and are written by the
/// play-along scoring loop (ban-02f.6); the manual editor in ban-02f.4 only
/// writes sessions.
///
/// Like every repository here, reads are `async`, writes return the stored
/// record, and the `observe…` methods hand a `ValueObservation` to
/// `ObservableQuery` so the practice log tab updates without a reload.
struct PractiseRepository: Sendable {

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
    static func live() -> PractiseRepository? {
        AppDatabase.live.map { PractiseRepository(database: $0) }
    }

    // MARK: - Reads

    /// Every session, newest first (ties broken by id so the order is stable).
    func sessions() async throws -> [PractiseSession] {
        try await writer.read { db in try Self.fetchSessions(db) }
    }

    func session(id: Int64) async throws -> PractiseSession? {
        try await writer.read { db in try PractiseSession.fetchOne(db, key: id) }
    }

    /// Entries of one session, in insertion order.
    func entries(forSession sessionId: Int64) async throws -> [PractiseEntry] {
        try await writer.read { db in
            try PractiseEntry
                .filter(Column("session_id") == sessionId)
                .order(Column("id"))
                .fetchAll(db)
        }
    }

    /// Every entry in the log, in insertion order.
    func allEntries() async throws -> [PractiseEntry] {
        try await writer.read { db in
            try PractiseEntry.order(Column("id")).fetchAll(db)
        }
    }

    func sessionCount() async throws -> Int {
        try await writer.read { db in try PractiseSession.fetchCount(db) }
    }

    /// Total logged time in seconds across every session (`NULL` durations
    /// count as 0).
    func totalDurationSeconds() async throws -> Int {
        try await writer.read { db in
            try Int.fetchOne(
                db,
                sql: "SELECT COALESCE(SUM(duration_seconds), 0) FROM practise_sessions") ?? 0
        }
    }

    // MARK: - Session writes

    /// Inserts `session` and returns it with the generated `id`.
    @discardableResult
    func addSession(_ session: PractiseSession) async throws -> PractiseSession {
        try await writer.write { db in
            var record = session
            try record.insert(db)
            return record
        }
    }

    /// Inserts when `session.id` is nil, otherwise updates the existing row.
    @discardableResult
    func saveSession(_ session: PractiseSession) async throws -> PractiseSession {
        try await writer.write { db in
            var record = session
            if record.id == nil {
                try record.insert(db)
            } else {
                try record.update(db)
            }
            return record
        }
    }

    /// Deletes the session; its entries cascade (schema v1). Returns whether a
    /// row was removed.
    @discardableResult
    func deleteSession(id: Int64) async throws -> Bool {
        try await writer.write { db in try PractiseSession.deleteOne(db, key: id) }
    }

    // MARK: - Entry writes

    /// Inserts `entry` and returns it with the generated `id`.
    @discardableResult
    func addEntry(_ entry: PractiseEntry) async throws -> PractiseEntry {
        try await writer.write { db in
            var record = entry
            try record.insert(db)
            return record
        }
    }

    /// Inserts when `entry.id` is nil, otherwise updates the existing row.
    @discardableResult
    func saveEntry(_ entry: PractiseEntry) async throws -> PractiseEntry {
        try await writer.write { db in
            var record = entry
            if record.id == nil {
                try record.insert(db)
            } else {
                try record.update(db)
            }
            return record
        }
    }

    @discardableResult
    func deleteEntry(id: Int64) async throws -> Bool {
        try await writer.write { db in try PractiseEntry.deleteOne(db, key: id) }
    }

    // MARK: - Observations

    /// Every session, newest first. Drives the practice log list.
    func observeSessions() -> ValueObservation<ValueReducers.Fetch<[PractiseSession]>> {
        ValueObservation.tracking { db in try Self.fetchSessions(db) }
    }

    /// Every entry, in insertion order.
    func observeEntries() -> ValueObservation<ValueReducers.Fetch<[PractiseEntry]>> {
        ValueObservation.tracking { db in
            try PractiseEntry.order(Column("id")).fetchAll(db)
        }
    }

    /// Entries of one session, in insertion order.
    func observeEntries(forSession sessionId: Int64) -> ValueObservation<ValueReducers.Fetch<[PractiseEntry]>> {
        ValueObservation.tracking { db in
            try PractiseEntry
                .filter(Column("session_id") == sessionId)
                .order(Column("id"))
                .fetchAll(db)
        }
    }

    /// Total logged seconds — cheap enough for the hub header.
    func observeTotalDurationSeconds() -> ValueObservation<ValueReducers.Fetch<Int>> {
        ValueObservation.tracking { db in
            try Int.fetchOne(
                db,
                sql: "SELECT COALESCE(SUM(duration_seconds), 0) FROM practise_sessions") ?? 0
        }
    }

    // MARK: - Fetch helpers

    private static func fetchSessions(_ db: Database) throws -> [PractiseSession] {
        try PractiseSession
            .order(Column("date").desc, Column("id").desc)
            .fetchAll(db)
    }
}
