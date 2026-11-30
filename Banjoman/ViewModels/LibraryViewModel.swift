import Foundation
import GRDB

/// View model behind `LibraryView` (ban-9af.6).
///
/// Owns the browse state — search text, sidebar facet selection, sort, table
/// selection — and the two reactive queries that back it: the filtered song
/// list and the sidebar facets. Both run through `ObservableQuery`, so an
/// import made anywhere in the app appears in the table live, and changing a
/// filter simply restarts the list observation with the new `SongFilter`.
///
/// A model built without a database (store could not be opened at launch)
/// still renders: `isAvailable` reports `false` and the views show why.
@MainActor
@Observable
final class LibraryViewModel {

    /// The filtered song rows (title/artist/tuning/difficulty/last played).
    let songsQuery: ObservableQuery<[Song]>

    /// Distinct tunings/tags/folders for the sidebar.
    let facetsQuery: ObservableQuery<SongFacets>

    /// Current browse constraints. Read-only outside: use the mutators so the
    /// observation restart is applied.
    private(set) var filter: SongFilter = .default

    /// The sidebar row highlighted (restores `filter`'s facet when unambiguous).
    private(set) var selectedRow: LibraryFilterRow? = .all

    /// Table selection; the preview pane (ban-9af.7) reads the song here.
    var selectedSongID: Int64?

    @ObservationIgnored private let repository: SongRepository?

    /// Pending debounced search refresh (see `setSearch`).
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    /// The filter the running observation was started with. Restarting on an
    /// unchanged filter would re-fetch identical rows, so it is skipped.
    @ObservationIgnored private var appliedFilter: SongFilter?

    // MARK: - Derived state

    var tracks: [Song] { songsQuery.value }
    var facets: SongFacets { facetsQuery.value }

    /// `true` when the library store is reachable.
    var isAvailable: Bool { repository != nil }

    /// `true` once the first facet fetch arrived (empty state must not flash
    /// before data loads).
    var isLoaded: Bool { facetsQuery.isLoaded && songsQuery.isLoaded }

    /// Library holds nothing at all — drives the "import something" empty state.
    var isEmptyLibrary: Bool { isLoaded && facets.songCount == 0 }

    /// Filters are on but nothing passes them — the "no matches" empty state.
    var isEmptyResult: Bool { isLoaded && tracks.isEmpty && !isEmptyLibrary }

    var hasActiveFilters: Bool { filter.hasActiveConstraints }

    /// The selected song, or `nil`. Kept in sync automatically: when a
    /// re-filter drops the selected row, the selection is dropped with it.
    var selectedSong: Song? {
        guard let id = selectedSongID else { return nil }
        return tracks.first { $0.id == id }
    }

    // MARK: - Setup

    init(repository: SongRepository?) {
        self.repository = repository
        self.songsQuery = ObservableQuery<[Song]>([])
        self.facetsQuery = ObservableQuery<SongFacets>(.empty)
        if let repository {
            facetsQuery.start(repository.observeFacets(), in: repository.writer)
            apply()
        }
    }

    /// Model over the database opened at launch.
    static func live() -> LibraryViewModel {
        LibraryViewModel(repository: SongRepository.live())
    }

    // MARK: - Mutators

    /// Search box text as stored on the filter. Exposed read/write so the
    /// `TextField` binds through the model: `clearFilters()` then resets the
    /// box along with the query (no view-local mirror to desync).
    var searchText: String {
        get { filter.search }
        set { setSearch(newValue) }
    }

    /// Search box text. Whitespace-only input counts as "no search". Restarts
    /// the query on a ~150 ms debounce so a fast typist doesn't run one FTS +
    /// LIKE scan per keystroke; facet/sort changes bypass the debounce.
    func setSearch(_ text: String) {
        guard filter.search != text else { return }
        filter.search = text
        searchTask?.cancel()
        searchTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard let self, !Task.isCancelled else { return }
            self.searchTask = nil
            self.apply()
        }
    }

    /// Picks a sidebar row: sets that facet dimension and leaves the other
    /// facet dimensions alone (so a tuning and a tag can compose); `.all`
    /// clears the facets. The search box is never touched.
    func select(_ row: LibraryFilterRow) {
        selectedRow = row
        switch row {
        case .all:
            filter.tuning = nil
            filter.tag = nil
            filter.folder = nil
        case .folder(let name):
            filter.folder = name
        case .tag(let name):
            filter.tag = name
        case .tuning(let name):
            filter.tuning = name
        }
        apply()
    }

    /// Sorts by `field`; picking the active field flips the direction.
    /// First pick of a date field starts newest-first.
    func setSort(_ field: SongSortField) {
        if filter.sortField == field {
            filter.ascending.toggle()
        } else {
            filter.sortField = field
            filter.ascending = !field.defaultsDescending
        }
        apply()
    }

    /// Clears search and facets (keeps the sort).
    func clearFilters() {
        searchTask?.cancel()
        searchTask = nil
        filter.search = ""
        filter.tuning = nil
        filter.tag = nil
        filter.folder = nil
        selectedRow = .all
        apply()
    }

    /// Restarts both observations — retry after a query error.
    func retry() {
        guard let repository else { return }
        facetsQuery.start(repository.observeFacets(), in: repository.writer)
        appliedFilter = nil
        apply()
    }

    // MARK: - Preview / player wiring (ban-9af.7)

    /// Loads the selected song into the app's `PlaybackViewModel` so the
    /// preview pane and the full player run it. Called from the views when the
    /// selection changes (`.task(id:)`), and safe to call repeatedly: a song
    /// that is already the loaded track is left untouched — re-loading it
    /// would rewind live playback.
    ///
    /// Clearing the selection (or a re-filter that drops the selected row)
    /// stops the player, which also closes the practice session (ban-02f.4).
    func loadSelectedTrack(into playback: PlaybackViewModel) async {
        guard let song = selectedSong else {
            playback.setPreviewNotice(nil)
            if playback.currentTrack != nil { playback.stop() }
            return
        }
        if let songID = song.id, playback.currentTrack?.id == songID { return }
        let track = Track(song: song)
        // Only MIDI renders through AVMIDIPlayer; other formats import fine
        // but have no preview pipeline yet, so show a neutral notice instead
        // of a raw CoreAudio failure in red (review MINOR).
        guard track.fileType == .midi else {
            playback.stop()
            playback.setPreviewNotice("Preview not available for \((song.fileFormat ?? track.fileType.rawValue).uppercased()) files yet — MIDI only.")
            return
        }
        await playback.load(track: track)
    }

    // MARK: - Observation control

    /// Points the list observation at the current filter (no-op when the
    /// store is missing or the filter is unchanged).
    private func apply() {
        guard let repository, appliedFilter != filter else { return }
        appliedFilter = filter
        songsQuery.start(repository.observeSongs(matching: filter), in: repository.writer)
    }
}
