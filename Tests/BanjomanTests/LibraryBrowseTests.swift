import XCTest
import GRDB
@testable import Banjoman

/// Covers ban-9af.6: the FTS5 index (migration v3, triggers, search), the
/// composed browse query (`SongFilter` → search + facets + sort), the facet
/// list, and `LibraryViewModel`'s reactive wiring.
///
/// Acceptance criteria:
///   • search finds an imported song by title substring
///   • filters compose correctly
final class LibraryBrowseTests: XCTestCase {

    private var database: AppDatabase!
    private var repository: SongRepository!

    override func setUpWithError() throws {
        database = try AppDatabase.inMemory()
        repository = SongRepository(database: database)
    }

    override func tearDownWithError() throws {
        repository = nil
        database = nil
    }

    // MARK: - Fixtures
    //
    // Three songs spread across tunings, tags, folders, difficulties and
    // last-played dates so every constraint has a discriminating value.

    @discardableResult
    private func seedFixtures() async throws -> (cripple: Song, joe: Song, sally: Song) {
        let cripple = try await repository.add(Song(
            title: "Cripple Creek",
            artist: "Henry Reed",
            tuning: "Double C",
            difficulty: 2,
            filePath: "Imports/songs/cripple.mid",
            fileFormat: "mid",
            lastPlayedAt: Date(timeIntervalSince1970: 1_700_000_200),
            tags: #"["bluegrass"]"#))
        let joe = try await repository.add(Song(
            title: "Old Joe Clark",
            artist: "Anonymous",
            tuning: "Open G",
            difficulty: 1,
            filePath: "Imports/joe.musicxml",
            fileFormat: "musicxml",
            lastPlayedAt: Date(timeIntervalSince1970: 1_700_000_100),
            tags: #"["bluegrass","easy"]"#))
        let sally = try await repository.add(Song(
            title: "Sally Goodin",
            tuning: "Open G",
            filePath: "Imports/sally.tef",
            fileFormat: "tef",
            tags: #"["oldTime"]"#))
        return (cripple, joe, sally)
    }

    // MARK: - Schema (migration v3)

    func testMigrationsBringTheDatabaseToV3() throws {
        XCTAssertEqual(database.schemaVersion, AppDatabase.currentSchemaVersion)
        XCTAssertEqual(database.schemaVersion, 3)
        let applied = try database.appliedMigrations()
        XCTAssertEqual(applied, ["v1", "v2", "v3"])
    }

    func testFTS5TableAndSyncTriggersExist() throws {
        let objects = try database.dbQueue.read { db in
            try String.fetchAll(db, sql: """
                SELECT type || ':' || name FROM sqlite_master
                WHERE name LIKE 'songs_fts%'
                """)
        }
        XCTAssertEqual(Set(objects), [
            "table:songs_fts",
            "table:songs_fts_data",
            "table:songs_fts_idx",
            "table:songs_fts_docsize",
            "table:songs_fts_config",
            "trigger:songs_fts_ai",
            "trigger:songs_fts_ad",
            "trigger:songs_fts_au",
        ])
    }

    /// A store created before this feature (schema v2 with rows) must become
    /// searchable once v3 runs — the backfill in the migration.
    func testMigrationBackfillsRowsImportedBeforeFTSIndexing() throws {
        let queue = try DatabaseQueue(configuration: AppDatabase.makeConfiguration())
        var migrator = DatabaseMigrator()
        DatabaseSchema.registerMigrations(on: &migrator)
        try migrator.migrate(queue, upTo: "v2")

        try queue.write { db in
            var legacy = Song(title: "Boil Them Cabbage Down")
            try legacy.insert(db)
        }

        try migrator.migrate(queue, upTo: "v3")

        let found = try queue.read { db in
            try Song.fetchAll(db, sql: """
                SELECT songs.* FROM songs
                JOIN songs_fts ON songs_fts.rowid = songs.id
                WHERE songs_fts MATCH '"cabbage"*'
                """)
        }
        XCTAssertEqual(found.map(\.title), ["Boil Them Cabbage Down"])
    }

    // MARK: - Search (acceptance criterion 1)

    /// The literal criterion: an imported song is found by a title substring.
    func testSearchFindsImportedSongByTitleSubstring() async throws {
        try await seedFixtures()

        // "ipple" is mid-word in "Cripple" — no FTS5 token can match it, this
        // is the LIKE fallback path.
        let bySubstring = try await repository.search("ipple")
        XCTAssertEqual(bySubstring.map(\.title), ["Cripple Creek"])

        // Prefix of a word: FTS5 index path.
        let byPrefix = try await repository.search("crip")
        XCTAssertEqual(byPrefix.map(\.title), ["Cripple Creek"])

        // Whole word, different case than stored.
        let byWord = try await repository.search("JOE")
        XCTAssertEqual(byWord.map(\.title), ["Old Joe Clark"])
    }

    func testSearchCoversArtistAndTagsAndNoMatchIsQuiet() async throws {
        try await seedFixtures()

        let byArtist = try await repository.search("reed")
        XCTAssertEqual(byArtist.map(\.title), ["Cripple Creek"])

        let byTag = try await repository.search("oldTime")
        XCTAssertEqual(byTag.map(\.title), ["Sally Goodin"])

        let miss = try await repository.search("nonexistentterm")
        XCTAssertTrue(miss.isEmpty)

        // All terms must match (AND semantics).
        let both = try await repository.search("old clark")
        XCTAssertEqual(both.map(\.title), ["Old Joe Clark"])
        let split = try await repository.search("old cripple")
        XCTAssertTrue(split.isEmpty)
    }

    /// Garbage that would break a raw FTS5 MATCH (quotes, operators) must be
    /// harmless.
    func testSearchSurvivesAdversarialQueries() async throws {
        try await seedFixtures()

        for query in ["\"", "AND", "NOT OR", "(unbalanced", "*~", "NEAR/3", "creek\"", "-", "🎵"] {
            do {
                _ = try await repository.search(query)
            } catch {
                XCTFail("query \(query.debugDescription) threw \(error)")
            }
        }
        // "AND" must be treated as the literal word, not the FTS5 keyword.
        let andSong = try await repository.add(Song(title: "And So On"))
        let found = try await repository.search("AND")
        XCTAssertEqual(found.map(\.id), [andSong.id])
    }

    func testFTSMatchesRankBeforeLikeOnlyMatches() async throws {
        // "ripple" is mid-word in "Cripple" (LIKE-only hit) and a token
        // prefix in "Ripples" (FTS hit) — assert the index hit leads.
        try await repository.add(Song(title: "Ain't No Cripple"))
        try await repository.add(Song(title: "Zorba Ripples"))

        let results = try await repository.search("ripple")
        XCTAssertEqual(results.map(\.title), ["Zorba Ripples", "Ain't No Cripple"],
                       "FTS hits come first even when title order is reversed")
    }

    func testTitleEditAndDeleteKeepTheIndexInSync() async throws {
        let song = try await repository.add(Song(title: "Draft Thing"))
        let id = try XCTUnwrap(song.id)

        var renamed = song
        renamed.title = "Cotton-Eyed Joe"
        try await repository.save(renamed)

        let stale = try await repository.search("draft")
        XCTAssertTrue(stale.isEmpty, "stale title must drop out")
        let hits = try await repository.search("cotton")
        XCTAssertEqual(hits.map(\.id), [id])

        // markPlayed UPDATEs the row too — the au trigger must not corrupt the
        // index over an unrelated column change.
        try await repository.markPlayed(id: id)
        let afterUpdate = try await repository.search("cotton")
        XCTAssertEqual(afterUpdate.map(\.id), [id])

        _ = try await repository.delete(id: id)
        let afterDelete = try await repository.search("cotton")
        XCTAssertTrue(afterDelete.isEmpty)
    }

    /// `%` and `_` in the box are literal characters, not LIKE wildcards.
    func testSearchTreatsLikeWildcardsAsLiterals() async throws {
        try await repository.add(Song(title: "50% Banjo"))
        try await repository.add(Song(title: "Plain Tune"))
        try await repository.add(Song(title: "Trip_Hammer"))

        // "%" alone leaves no FTS term; only the LIKE fallback runs.
        let percent = try await repository.search("%")
        XCTAssertEqual(percent.map(\.title), ["50% Banjo"], "% must not match every row")
        let underscore = try await repository.search("_")
        XCTAssertEqual(underscore.map(\.title), ["Trip_Hammer"], "_ must not match any single char")
    }

    // MARK: - Filter composition (acceptance criterion 2)

    func testTuningFacetAlone() async throws {
        try await seedFixtures()
        var filter = SongFilter()
        filter.tuning = "Open G"
        let titles = try await repository.songs(matching: filter).map(\.title)
        XCTAssertEqual(titles, ["Old Joe Clark", "Sally Goodin"])
    }

    func testTagAndTuningAndSearchComposeWithAND() async throws {
        try await seedFixtures()

        var filter = SongFilter()
        filter.tuning = "Open G"
        filter.tag = "bluegrass"
        let tunedAndTagged = try await repository.songs(matching: filter)
        XCTAssertEqual(tunedAndTagged.map(\.title), ["Old Joe Clark"])

        // Adding the search box narrows further; a contradicting term empties.
        filter.search = "joe"
        let allThree = try await repository.songs(matching: filter)
        XCTAssertEqual(allThree.map(\.title), ["Old Joe Clark"])
        filter.search = "cripple"   // Cripple Creek fails tuning AND tag
        let none = try await repository.songs(matching: filter)
        XCTAssertTrue(none.isEmpty)
    }

    func testFolderFacetMatchesDirectParentOnly() async throws {
        try await seedFixtures()   // Imports/ holds joe+sally, Imports/songs holds cripple

        var filter = SongFilter()
        filter.folder = "Imports"
        let top = try await repository.songs(matching: filter)
        XCTAssertEqual(top.map(\.title), ["Old Joe Clark", "Sally Goodin"])

        filter.folder = "Imports/songs"
        let nested = try await repository.songs(matching: filter)
        XCTAssertEqual(nested.map(\.title), ["Cripple Creek"])

        // Folder composes with the other dimensions.
        filter.folder = "Imports"
        filter.tuning = "Open G"
        filter.search = "sally"
        let composed = try await repository.songs(matching: filter)
        XCTAssertEqual(composed.map(\.title), ["Sally Goodin"])
    }

    func testEmptyFilterReturnsWholeLibrary() async throws {
        try await seedFixtures()
        let all = try await repository.songs(matching: .default)
        XCTAssertEqual(all.count, 3)
    }

    // MARK: - Sort

    func testSortByDifficultyGroupsUnratedLast() async throws {
        try await seedFixtures()
        var filter = SongFilter()
        filter.sortField = .difficulty
        filter.ascending = true
        let ascending = try await repository.songs(matching: filter)
        XCTAssertEqual(ascending.map(\.title),
                       ["Old Joe Clark", "Cripple Creek", "Sally Goodin"])

        filter.ascending = false
        let descending = try await repository.songs(matching: filter)
        XCTAssertEqual(descending.map(\.title),
                       ["Cripple Creek", "Old Joe Clark", "Sally Goodin"])
    }

    func testSortByLastPlayedGroupsNeverPlayedLastRegardlessOfDirection() async throws {
        try await seedFixtures()
        var filter = SongFilter()
        filter.sortField = .lastPlayed
        filter.ascending = false   // newest first — the useful default
        let newestFirst = try await repository.songs(matching: filter)
        XCTAssertEqual(newestFirst.map(\.title),
                       ["Cripple Creek", "Old Joe Clark", "Sally Goodin"])

        filter.ascending = true
        let oldestFirst = try await repository.songs(matching: filter)
        XCTAssertEqual(oldestFirst.map(\.title),
                       ["Old Joe Clark", "Cripple Creek", "Sally Goodin"],
                       "unplayed Sally stays last when flipping direction")
    }

    func testSortByTitleIsCaseInsensitiveBothDirections() async throws {
        try await repository.add(Song(title: "apple"))
        try await repository.add(Song(title: "Banana"))
        var filter = SongFilter()
        let up = try await repository.songs(matching: filter)
        XCTAssertEqual(up.map(\.title), ["apple", "Banana"])
        filter.ascending = false
        let down = try await repository.songs(matching: filter)
        XCTAssertEqual(down.map(\.title), ["Banana", "apple"])
    }

    func testSortByArtistGroupsMissingLast() async throws {
        try await seedFixtures()
        var filter = SongFilter()
        filter.sortField = .artist
        let titles = try await repository.songs(matching: filter).map(\.title)
        XCTAssertEqual(titles, ["Old Joe Clark", "Cripple Creek", "Sally Goodin"])
    }

    // MARK: - Facets

    func testFacetsListDistinctValuesWithCounts() async throws {
        try await seedFixtures()
        let facets = try await repository.facets()

        XCTAssertEqual(facets.songCount, 3)
        XCTAssertEqual(facets.tunings.map(\.name), ["Double C", "Open G"])
        XCTAssertEqual(facets.tunings.map(\.count), [1, 2])
        XCTAssertEqual(facets.tags.map(\.name), ["bluegrass", "easy", "oldTime"])
        XCTAssertEqual(facets.tags.first?.count, 2)   // bluegrass on two songs
        XCTAssertEqual(facets.folders.map(\.name), ["Imports", "Imports/songs"])
        XCTAssertEqual(facets.folders.map(\.count), [2, 1])
    }

    func testFacetsSkipMissingValuesAndBadTagJSON() async throws {
        try await repository.add(Song(title: "Bare", tags: "not json"))
        let facets = try await repository.facets()
        XCTAssertEqual(facets.songCount, 1)
        XCTAssertTrue(facets.tags.isEmpty)
        XCTAssertTrue(facets.folders.isEmpty)
        XCTAssertTrue(facets.tunings.isEmpty)
    }

    func testSongHelpersParseTagsAndFolders() {
        let song = Song(title: "X", filePath: "Imports/songs/y.mid",
                        tags: #"["bluegrass", "key of G"]"#)
        XCTAssertEqual(song.tagNames, ["bluegrass", "key of G"])
        XCTAssertEqual(song.folderName, "Imports/songs")

        XCTAssertNil(Song(title: "X").folderName)
        XCTAssertNil(Song(title: "X", filePath: "loose.mid").folderName)
        XCTAssertTrue(Song(title: "X", tags: "{broken").tagNames.isEmpty)
    }

    func testFTSMatchExpressionBuilding() {
        XCTAssertEqual(SongRepository.ftsMatchExpression(from: "Old Joe"),
                       "\"Old\"* \"Joe\"*")
        XCTAssertEqual(SongRepository.ftsMatchExpression(from: "  crip's!  "), "\"crips\"*")
        XCTAssertNil(SongRepository.ftsMatchExpression(from: "--- \"\""))
    }

    // MARK: - View model wiring (reactive browse)

    @MainActor
    func testInsertWhileFilteredAppearsWithoutRefresh() async throws {
        try await seedFixtures()
        let model = LibraryViewModel(repository: repository)
        await waitUntil { model.isLoaded }
        XCTAssertEqual(model.tracks.count, 3)

        model.select(.tuning("Open G"))
        await waitUntil { model.tracks.count == 2 }
        XCTAssertEqual(model.tracks.map(\.title), ["Old Joe Clark", "Sally Goodin"])
        XCTAssertFalse(model.isEmptyLibrary)

        // A matching import lands live…
        try await repository.add(Song(title: "Boil Them Cabbage Down", tuning: "Open G"))
        await waitUntil { model.tracks.count == 3 }
        XCTAssertTrue(model.tracks.contains { $0.title == "Boil Them Cabbage Down" })
        // …and a non-matching one does not, but the facets see it.
        try await repository.add(Song(title: "Unrelated", tuning: "Sawmill"))
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(model.tracks.count, 3, "filtered list must not leak other tunings")
        await waitUntil { model.facets.tunings.count == 3 }
        XCTAssertEqual(model.facets.songCount, 5)
    }

    @MainActor
    func testSearchBoxAndClearFiltersDriveTheTable() async throws {
        try await seedFixtures()
        let model = LibraryViewModel(repository: repository)
        await waitUntil { model.isLoaded }

        model.setSearch("joe")
        await waitUntil { model.tracks.map(\.title) == ["Old Joe Clark"] }
        XCTAssertTrue(model.hasActiveFilters)

        model.select(.tag("oldTime"))
        // Search "joe" AND tag oldTime: nothing survives both.
        await waitUntil { model.tracks.isEmpty }
        XCTAssertFalse(model.isEmptyLibrary, "must offer clear, not the import CTA")
        XCTAssertTrue(model.isEmptyResult)

        model.clearFilters()
        await waitUntil { model.tracks.count == 3 }
        XCTAssertFalse(model.hasActiveFilters)
        XCTAssertEqual(model.selectedRow, .all)
        // Review finding (search-box desync): clearing must reset the box too.
        XCTAssertEqual(model.searchText, "")
    }

    /// Mid-word tag substring: only the LIKE fallback over `tags` can match.
    func testSearchCoversMidWordTagSubstring() async throws {
        try await seedFixtures()   // bluegrass tags on Joe and Cripple

        let hits = try await repository.search("uegr")   // inside "bluegrass"
        XCTAssertEqual(hits.map(\.title), ["Cripple Creek", "Old Joe Clark"])
    }

    @MainActor
    func testSidebarFacetsFromDifferentSectionsCompose() async throws {
        try await seedFixtures()
        let model = LibraryViewModel(repository: repository)
        await waitUntil { model.isLoaded }

        model.select(.folder("Imports"))
        await waitUntil { model.tracks.count == 2 }
        model.select(.tuning("Open G"))
        await waitUntil { model.tracks.count == 2 && model.filter.tuning == "Open G" }
        // Folder from the first click survived the tuning click: composed.
        XCTAssertEqual(model.filter.folder, "Imports")
        XCTAssertEqual(model.tracks.map(\.title), ["Old Joe Clark", "Sally Goodin"])
    }

    @MainActor
    func testSortControlAppliesThroughRepository() async throws {
        try await seedFixtures()
        let model = LibraryViewModel(repository: repository)
        await waitUntil { model.isLoaded }

        XCTAssertEqual(model.tracks.map(\.title),
                       ["Cripple Creek", "Old Joe Clark", "Sally Goodin"])
        model.setSort(.title)   // same field → flip direction
        await waitUntil { model.tracks.first?.title == "Sally Goodin" }
        model.setSort(.difficulty)
        await waitUntil { model.tracks.map(\.title)
            == ["Old Joe Clark", "Cripple Creek", "Sally Goodin"] }
        model.setSort(.lastPlayed)   // date fields default newest-first
        XCTAssertFalse(model.filter.ascending)
    }

    @MainActor
    func testEmptyLibraryStateSelectsImportCTAFlag() async throws {
        let model = LibraryViewModel(repository: repository)
        await waitUntil { model.isLoaded }
        XCTAssertTrue(model.isEmptyLibrary)
        XCTAssertFalse(model.isEmptyResult)

        try await repository.add(Song(title: "First In"))
        await waitUntil { model.tracks.count == 1 }
        XCTAssertFalse(model.isEmptyLibrary)
    }

    @MainActor
    func testSelectionTracksTheFilteredRows() async throws {
        let fixtures = try await seedFixtures()
        let model = LibraryViewModel(repository: repository)
        await waitUntil { model.isLoaded }

        model.selectedSongID = fixtures.joe.id
        XCTAssertEqual(model.selectedSong?.title, "Old Joe Clark")

        model.setSearch("cripple")
        await waitUntil { model.tracks.map(\.title) == ["Cripple Creek"] }
        // Joe is filtered out; the preview must not keep serving him.
        XCTAssertNil(model.selectedSong)
    }

    @MainActor
    func testModelWithoutDatabaseStaysAvailableFalse() async throws {
        let model = LibraryViewModel(repository: nil)
        XCTAssertFalse(model.isAvailable)
        XCTAssertFalse(model.isLoaded)
        model.setSearch("anything")   // must not crash
        XCTAssertEqual(model.tracks, [])
    }

    // MARK: - Helpers

    @MainActor
    private func waitUntil(
        timeout: TimeInterval = 3,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: @MainActor () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline {
                XCTFail("timed out waiting for library state", file: file, line: line)
                return
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }
}
