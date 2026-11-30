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

    // MARK: - Library browse (ban-9af.6)

    /// Title/artist/tag search over the `songs_fts` FTS5 index. Results are
    /// relevance-ordered when a search is active (index hits first, then the
    /// filter's sort); blank input returns the whole library sorted by title.
    func search(_ query: String) async throws -> [Song] {
        try await writer.read { db in
            try Self.fetch(db, filter: SongFilter(search: query))
        }
    }

    /// Songs passing every constraint in `filter` (search AND facets), in the
    /// filter's sort order. This single entry point is what makes the
    /// acceptance criterion "filters compose correctly" a property of one
    /// query rather than view-side chaining.
    func songs(matching filter: SongFilter) async throws -> [Song] {
        try await writer.read { db in try Self.fetch(db, filter: filter) }
    }

    /// Live version of `songs(matching:)`: re-fetches whenever `songs`
    /// changes, so imports land in the table with no refresh.
    func observeSongs(matching filter: SongFilter) -> ValueObservation<ValueReducers.Fetch<[Song]>> {
        ValueObservation.tracking { db in try Self.fetch(db, filter: filter) }
    }

    /// Distinct tunings, tags and folders across the whole library (sidebar).
    func facets() async throws -> SongFacets {
        try await writer.read { db in try SongFacets.compute(from: Self.fetchAll(db)) }
    }

    /// Live version of `facets()`.
    func observeFacets() -> ValueObservation<ValueReducers.Fetch<SongFacets>> {
        ValueObservation.tracking { db in try SongFacets.compute(from: Self.fetchAll(db)) }
    }

    // MARK: - Browse SQL

    /// One SELECT covering search + facets + sort. Every user value is bound
    /// as a parameter; the only interpolated SQL is generated by this file.
    static func fetch(_ db: Database, filter: SongFilter) throws -> [Song] {
        var conditions: [String] = []
        var arguments: [String: (any DatabaseValueConvertible)?] = [:]
        var orderBy: [String] = []

        let search = filter.trimmedSearch
        if !search.isEmpty {
            // FTS5 matches whole words and word prefixes ("crip" → Cripple);
            // the LIKE fallback keeps true mid-word substrings ("ipple")
            // working, which the acceptance criteria require, over all three
            // indexed columns. FTS hits sort before LIKE-only hits.
            var searchParts = [
                """
                (title COLLATE NOCASE LIKE :like ESCAPE '\\'
                 OR ifnull(artist, '') COLLATE NOCASE LIKE :like ESCAPE '\\'
                 OR tags COLLATE NOCASE LIKE :like ESCAPE '\\')
                """,
            ]
            arguments["like"] = "%\(escapeLike(search))%"
            if let match = ftsMatchExpression(from: search) {
                arguments["match"] = match
                searchParts.insert(
                    "EXISTS (SELECT 1 FROM songs_fts WHERE songs_fts.rowid = songs.id"
                        + " AND songs_fts MATCH :match)",
                    at: 0)
                orderBy.append(
                    "(SELECT 1 FROM songs_fts WHERE songs_fts.rowid = songs.id"
                        + " AND songs_fts MATCH :match) DESC")
            }
            conditions.append("(\(searchParts.joined(separator: " OR ")))")
        }

        if let tuning = filter.tuning {
            conditions.append("tuning = :tuning")
            arguments["tuning"] = tuning
        }
        if let tag = filter.tag {
            // `tags` is a JSON array text (`["bluegrass", …]`); matching the
            // quoted name finds the array entry without parsing every row.
            conditions.append("instr(tags, '\"' || :tag || '\"') > 0")
            arguments["tag"] = tag
        }
        if let folder = filter.folder {
            // Folder is the DIRECT parent directory of `file_path` (matches
            // `Song.folderName`, which builds the sidebar): a song lives in
            // folder F when its path starts with "F/" and has no further "/"
            // after it.
            conditions.append(
                """
                (file_path LIKE :folderPattern ESCAPE '\\'
                 AND instr(substr(file_path, length(:folder) + 2), '/') = 0)
                """
            )
            arguments["folderPattern"] = escapeLike(folder) + "/%"
            arguments["folder"] = folder
        }

        orderBy.append(contentsOf: orderTerms(for: filter))

        let sql = """
            SELECT * FROM songs
            \(conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND "))
            ORDER BY \(orderBy.joined(separator: ", "))
            """
        return try Song.fetchAll(db, sql: sql, arguments: StatementArguments(arguments))
    }

    /// Turns user text into an FTS5 query: alphanumeric runs become quoted
    /// prefix phrases ANDed together ("Old Joe" → `"Old"* "Joe"*`). Quoting
    /// keeps FTS5 keywords (`AND`, `NOT`) and stray operators inert, and
    /// dropping non-alphanumerics makes any remaining input safe to pass to
    /// MATCH. `nil` means no word survives; the LIKE fallback carries the
    /// search instead.
    static func ftsMatchExpression(from query: String) -> String? {
        let terms = query
            .split(whereSeparator: { $0.isWhitespace })
            .map { term in String(term.filter { $0.isLetter || $0.isNumber }) }
            .filter { !$0.isEmpty }
        guard !terms.isEmpty else { return nil }
        return terms.map { "\"\($0)\"*" }.joined(separator: " ")
    }

    /// `ORDER BY` for a sort field: missing values group last under the
    /// default ascending read, then the title tiebreak keeps order stable.
    static func orderTerms(for filter: SongFilter) -> [String] {
        let direction = filter.ascending ? "ASC" : "DESC"
        let terms: [String]
        switch filter.sortField {
        case .title:
            terms = ["title COLLATE NOCASE \(direction)"]
        case .artist:
            terms = ["artist IS NULL", "artist COLLATE NOCASE \(direction)"]
        case .tuning:
            terms = ["tuning IS NULL", "tuning COLLATE NOCASE \(direction)"]
        case .difficulty:
            terms = ["difficulty IS NULL", "difficulty \(direction)"]
        case .lastPlayed:
            terms = ["last_played_at IS NULL", "last_played_at \(direction)"]
        case .dateAdded:
            terms = ["imported_at \(direction)"]
        }
        return terms + ["title COLLATE NOCASE ASC"]
    }

    /// Escapes LIKE wildcards (and the escape character) in user input.
    static func escapeLike(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }
}
