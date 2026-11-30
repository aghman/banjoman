import SwiftUI

/// Music library browser (ban-9af.6): sidebar facets (All / Folders / Tags /
/// Tunings), a sortable table of the library, an FTS5 search box, and the
/// empty states. Layout follows UI_WIREFRAMES.md §3; all browse logic lives in
/// `LibraryViewModel` / `SongRepository` — this file is layout only.
///
/// ban-9af.7 wired the right pane: selecting a row loads the song into the
/// app-owned `PlaybackViewModel` (`.task(id:)` → `loadSelectedTrack`), the
/// pane shows metadata + a tab placeholder + the transport, and double-click
/// (or "Open Player") pushes the full `TrackPlayerView`.
struct LibraryView: View {
    let playbackModel: PlaybackViewModel

    @State private var model = LibraryViewModel.live()
    @State private var importModel = ImportViewModel.live()
    @State private var isImportSheetPresented = false
    @State private var isPlayerPresented = false

    var body: some View {
        HSplitView {
            filterSidebar
                .frame(minWidth: 170, idealWidth: 190, maxWidth: 240)
            trackTable
                .frame(minWidth: 420, maxWidth: .infinity)
            previewPane
                .frame(minWidth: 300, idealWidth: 360, maxWidth: 480)
        }
        .background(Color(hex: "1E1E1E"))
        .sheet(isPresented: $isImportSheetPresented) {
            ImportSheet(model: importModel)
        }
        // ban-9af.7: selecting a row loads it into the app-owned player; the
        // task re-runs only when the selected song actually changes, and
        // `loadSelectedTrack` no-ops when that track is already loaded.
        .task(id: model.selectedSong?.id) {
            await model.loadSelectedTrack(into: playbackModel)
        }
        .navigationDestination(isPresented: $isPlayerPresented) {
            TrackPlayerView(playback: playbackModel)
        }
    }

    // MARK: - Filter sidebar

    private var filterSidebar: some View {
        List(selection: sidebarSelection) {
            sidebarRow(.all, count: model.facets.songCount)

            if !model.facets.folders.isEmpty {
                Section("Folders") {
                    ForEach(model.facets.folders) { facet in
                        sidebarRow(.folder(facet.name), count: facet.count)
                    }
                }
            }
            if !model.facets.tags.isEmpty {
                Section("Tags") {
                    ForEach(model.facets.tags) { facet in
                        sidebarRow(.tag(facet.name), count: facet.count)
                    }
                }
            }
            if !model.facets.tunings.isEmpty {
                Section("Tunings") {
                    ForEach(model.facets.tunings) { facet in
                        sidebarRow(.tuning(facet.name), count: facet.count)
                    }
                }
            }
        }
        .listStyle(SidebarListStyle())
        .scrollContentBackground(.hidden)
        .background(Color(hex: "8B5A2B").opacity(0.15))
        .overlay(alignment: .topTrailing) {
            if model.hasActiveFilters {
                Button("Clear") { model.clearFilters() }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundColor(Color(hex: "F5A623"))
                    .padding(8)
            }
        }
    }

    private func sidebarRow(_ row: LibraryFilterRow, count: Int) -> some View {
        HStack {
            Label(row.name, systemImage: row == .all
                ? LibrarySection.all.systemImage
                : icon(for: row))
                .font(.callout)
                .foregroundColor(Color(hex: "E6E6E6"))
                .lineLimit(1)
            Spacer(minLength: 4)
            Text("\(count)")
                .font(.caption)
                .foregroundColor(Color(hex: "9A9A9A"))
        }
        .tag(row)
    }

    private func icon(for row: LibraryFilterRow) -> String {
        switch row {
        case .all: return LibrarySection.all.systemImage
        case .folder: return LibrarySection.folders.systemImage
        case .tag: return LibrarySection.tags.systemImage
        case .tuning: return LibrarySection.tunings.systemImage
        }
    }

    /// Sidebar highlight mirrors the model's facet selection; `.all` is the
    /// fallback when no single facet is active (blank table or composed
    /// facets, which the table itself shows).
    private var sidebarSelection: Binding<LibraryFilterRow?> {
        Binding(
            get: { model.selectedRow },
            set: { if let row = $0 { model.select(row) } }
        )
    }

    // MARK: - Table

    private var trackTable: some View {
        let rows = model.tracks.compactMap(LibrarySongRow.init(song:))

        return VStack(alignment: .leading, spacing: 0) {
            toolbar(rowsEmpty: rows.isEmpty)

            if !model.isAvailable {
                messagePane(
                    icon: "exclamationmark.triangle",
                    text: "The music library database could not be opened.")
            } else if model.isEmptyLibrary {
                emptyLibraryPane
            } else if model.isEmptyResult {
                noResultsPane
            } else {
                Table(rows, selection: tableSelection) {
                    TableColumn("Title") { Text($0.song.title) }
                        .width(min: 160)
                    TableColumn("Artist") { Text($0.song.artist ?? "—") }
                        .width(min: 100, ideal: 130)
                    TableColumn("Tuning") { Text($0.song.tuning ?? "—") }
                        .width(min: 70, ideal: 90)
                    TableColumn("Difficulty") { difficultyDots($0.song.difficulty) }
                        .width(min: 64, ideal: 74)
                    TableColumn("Last Played") { Text(lastPlayed($0.song.lastPlayedAt)) }
                        .width(min: 90, ideal: 110)
                }
                .tableStyle(.inset(alternatesRowBackgrounds: true))
                .background(Color(hex: "1E1E1E"))
                // Wireframes §3: double-click opens the full player. The table
                // consumes single clicks for selection, so the double-tap is a
                // simultaneous gesture; the preview pane's "Open Player"
                // button is the explicit path.
                .simultaneousGesture(
                    TapGesture(count: 2).onEnded {
                        if model.selectedSong != nil { isPlayerPresented = true }
                    }
                )
                .accessibilityIdentifier("library.table")
                .overlay(alignment: .center) {
                    if model.songsQuery.error != nil {
                        queryErrorPane
                    }
                }
            }

            statusLine
        }
    }

    private func toolbar(rowsEmpty: Bool) -> some View {
        HStack(spacing: 10) {
            Text("Library")
                .font(.title2.weight(.semibold))
                .foregroundColor(Color(hex: "E6E6E6"))

            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(Color(hex: "9A9A9A"))
                TextField("Search title, artist, tag", text: Binding(
                    get: { model.searchText },
                    set: { model.setSearch($0) }
                ))
                .textFieldStyle(.plain)
                .frame(minWidth: 140)
                if !model.searchText.isEmpty {
                    Button {
                        model.setSearch("")
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(Color(hex: "9A9A9A"))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(6)
            .background(Color(hex: "2A2A2A"))
            .clipShape(RoundedRectangle(cornerRadius: 6))

            SortMenu(model: model)

            Spacer()

            Button {
                isImportSheetPresented = true
            } label: {
                Label("Import", systemImage: "square.and.arrow.down")
            }
            .disabled(rowsEmpty && !model.isAvailable)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private func difficultyDots(_ difficulty: Int?) -> some View {
        HStack(spacing: 2) {
            ForEach(1...5, id: \.self) { step in
                Circle()
                    .fill(step <= (difficulty ?? 0)
                        ? Color(hex: "F5A623")
                        : Color(hex: "9A9A9A").opacity(0.35))
                    .frame(width: 5, height: 5)
            }
        }
        .accessibilityLabel(difficulty.map(String.init) ?? "unrated")
    }

    private func lastPlayed(_ date: Date?) -> String {
        guard let date else { return "Never" }
        return date.formatted(.relative(presentation: .named))
    }

    /// Table selection is `Int64?` (row ids), which is exactly what the model
    /// stores for the preview pane to read.
    private var tableSelection: Binding<Int64?> {
        Binding(
            get: { model.selectedSongID },
            set: { model.selectedSongID = $0 }
        )
    }

    // MARK: - Empty states

    private var emptyLibraryPane: some View {
        VStack(spacing: 12) {
            Image(systemName: "music.note.list")
                .font(.system(size: 44))
                .foregroundColor(Color(hex: "9A9A9A"))
            Text("Your library is empty")
                .font(.title3)
                .foregroundColor(Color(hex: "E6E6E6"))
            Text("Import .tef, .musicxml, .gp5, .mid files to get started.")
                .font(.callout)
                .foregroundColor(Color(hex: "9A9A9A"))
            Button("Import Files…") { isImportSheetPresented = true }
                .buttonStyle(.borderedProminent)
                .tint(Color(hex: "8B5A2B"))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var noResultsPane: some View {
        VStack(spacing: 12) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 36))
                .foregroundColor(Color(hex: "9A9A9A"))
            Text("No songs match your search and filters")
                .font(.title3)
                .foregroundColor(Color(hex: "E6E6E6"))
            Button("Clear Filters") { model.clearFilters() }
                .buttonStyle(.bordered)
                .tint(Color(hex: "F5A623"))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var queryErrorPane: some View {
        VStack(spacing: 12) {
            Text("The library list could not be fetched.")
                .foregroundColor(Color(hex: "9A9A9A"))
            Button("Retry") { model.retry() }
                .buttonStyle(.bordered)
                .tint(Color(hex: "F5A623"))
        }
        .padding()
        .background(Color(hex: "1E1E1E").opacity(0.9))
    }

    private func messagePane(icon: String, text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 34))
                .foregroundColor(Color(hex: "9A9A9A"))
            Text(text)
                .foregroundColor(Color(hex: "9A9A9A"))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var statusLine: some View {
        HStack {
            Text(statusText)
                .font(.caption)
                .foregroundColor(Color(hex: "9A9A9A"))
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
    }

    private var statusText: String {
        if !model.isLoaded { return "Loading library…" }
        if model.hasActiveFilters {
            return "\(model.tracks.count) of \(model.facets.songCount) songs"
        }
        return "\(model.facets.songCount) songs"
    }

    // MARK: - Preview pane (ban-9af.7)

    private var previewPane: some View {
        TrackPreviewPane(
            song: model.selectedSong,
            playback: playbackModel,
            openPlayer: { isPlayerPresented = true }
        )
    }
}

/// Toolbar sort control. Sort is model-driven (the repository's `ORDER BY`) so
/// the same order applies to whatever filter is active.
private struct SortMenu: View {
    let model: LibraryViewModel

    var body: some View {
        Menu {
            ForEach(SongSortField.allCases) { field in
                Button {
                    model.setSort(field)
                } label: {
                    if model.filter.sortField == field {
                        Label(field.title, systemImage: model.filter.ascending
                            ? "chevron.up" : "chevron.down")
                    } else {
                        Text(field.title)
                    }
                }
            }
        } label: {
            Label("Sort: \(model.filter.sortField.title)", systemImage: "arrow.up.arrow.down")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }
}

/// Table row adapter. `Song.id` is `Int64?` (pre-insert value), which makes
/// `Song` awkward as a `Table` row type; rows shown in the table are always
/// stored songs, so the id is unwrapped here and the selection binds to it.
struct LibrarySongRow: Identifiable {
    let song: Song
    var id: Int64 { song.id! }

    init?(song: Song) {
        guard song.id != nil else { return nil }
        self.song = song
    }
}
