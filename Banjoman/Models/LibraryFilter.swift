import Foundation

// MARK: - Sidebar structure (ban-9af.6)

/// Groups shown in the Library sidebar (UI_WIREFRAMES.md §3: All, Folders,
/// Tags, Tunings).
enum LibrarySection: String, CaseIterable, Identifiable {
    case all
    case folders
    case tags
    case tunings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All"
        case .folders: return "Folders"
        case .tags: return "Tags"
        case .tunings: return "Tunings"
        }
    }

    var systemImage: String {
        switch self {
        case .all: return "music.note.list"
        case .folders: return "folder"
        case .tags: return "tag"
        case .tunings: return "tuningfork"
        }
    }
}

/// One selectable row of the Library sidebar. Selecting a row constrains the
/// matching filter dimension (`folder`, `tag` or `tuning`) and leaves the
/// others alone, so rows from different sections compose with each other and
/// with the search box.
enum LibraryFilterRow: Hashable, Identifiable, Sendable {
    case all
    case folder(String)
    case tag(String)
    case tuning(String)

    var id: String {
        switch self {
        case .all: return "all"
        case .folder(let name): return "folder:\(name)"
        case .tag(let name): return "tag:\(name)"
        case .tuning(let name): return "tuning:\(name)"
        }
    }

    var name: String {
        switch self {
        case .all: return "All Songs"
        case .folder(let name), .tag(let name), .tuning(let name): return name
        }
    }
}

// MARK: - Sorting

/// Table columns the library can be ordered by (ARCHITECTURE.md §4 row spec).
enum SongSortField: String, CaseIterable, Identifiable {
    case title
    case artist
    case tuning
    case difficulty
    case lastPlayed
    case dateAdded

    var id: String { rawValue }

    var title: String {
        switch self {
        case .title: return "Title"
        case .artist: return "Artist"
        case .tuning: return "Tuning"
        case .difficulty: return "Difficulty"
        case .lastPlayed: return "Last Played"
        case .dateAdded: return "Date Added"
        }
    }

    /// Newest-first reads better for date columns; A–Z for the rest.
    var defaultsDescending: Bool { self == .lastPlayed || self == .dateAdded }
}

// MARK: - Filter value

/// Everything that constrains the library listing: free-text search, the
/// sidebar facets and the table sort. Pure value — `SongRepository` turns it
/// into one SQL query, which is what makes "filters compose" testable.
struct SongFilter: Equatable, Sendable {
    /// Search box text (FTS5-backed, see `SongRepository.search`).
    var search: String = ""
    /// Exact-match tuning facet, `nil` = unfiltered.
    var tuning: String?
    /// Tag facet (matched inside the JSON `tags` array), `nil` = unfiltered.
    var tag: String?
    /// Parent folder of `file_path` (e.g. `"Imports"`), `nil` = unfiltered.
    var folder: String?
    var sortField: SongSortField = .title
    var ascending: Bool = true

    static let `default` = SongFilter()

    /// Search text with surrounding whitespace removed.
    var trimmedSearch: String {
        search.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `true` when any search text or facet is active.
    var hasActiveConstraints: Bool {
        !trimmedSearch.isEmpty || tuning != nil || tag != nil || folder != nil
    }
}

// MARK: - Facets

/// A sidebar entry: one distinct value and how many songs carry it.
struct LibraryFacet: Equatable, Sendable, Identifiable {
    let name: String
    let count: Int

    var id: String { name }
}

/// Distinct tunings, tags and folders across the whole library, used to build
/// the sidebar. Computed from the song rows rather than separate SQL queries
/// so the facet list and the table always agree.
struct SongFacets: Equatable, Sendable {
    var tunings: [LibraryFacet] = []
    var tags: [LibraryFacet] = []
    var folders: [LibraryFacet] = []
    var songCount: Int = 0

    static let empty = SongFacets()

    /// Facets derived from every stored song. Values sort case-insensitively
    /// (like the table), and songs without a value are skipped.
    static func compute(from songs: [Song]) -> SongFacets {
        var tunings: [String: Int] = [:]
        var tags: [String: Int] = [:]
        var folders: [String: Int] = [:]

        for song in songs {
            if let tuning = song.tuning, !tuning.isEmpty {
                tunings[tuning, default: 0] += 1
            }
            for tag in song.tagNames where !tag.isEmpty {
                tags[tag, default: 0] += 1
            }
            if let folder = song.folderName, !folder.isEmpty {
                folders[folder, default: 0] += 1
            }
        }

        func facets(_ counts: [String: Int]) -> [LibraryFacet] {
            counts
                .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
                .map { LibraryFacet(name: $0.key, count: $0.value) }
        }

        return SongFacets(
            tunings: facets(tunings),
            tags: facets(tags),
            folders: facets(folders),
            songCount: songs.count)
    }
}

// MARK: - Song helpers (kept out of the record file)

extension Song {
    /// The `tags` JSON array decoded; malformed text yields no tags.
    var tagNames: [String] {
        guard let data = tags.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return decoded
    }

    /// Directory portion of `filePath` (`"Imports/roll.mid"` → `"Imports"`);
    /// `nil` for songs with no stored file. Files at the Documents root have
    /// no folder and are left out of the Folders facet.
    var folderName: String? {
        guard let path = filePath, let slash = path.lastIndex(of: "/") else { return nil }
        let folder = String(path[..<slash])
        return folder.isEmpty ? nil : folder
    }
}
