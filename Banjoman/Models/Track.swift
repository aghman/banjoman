import Foundation

/// A song/track in the music library.
struct Track: Identifiable, Codable, Equatable {
    var id: Int64?
    let title: String
    let artist: String?
    let tuning: String?      // e.g. "Open G"
    let difficulty: Int?     // 1–5
    let filePath: String     // relative path in app container
    let fileType: FileType
    let tags: [String]
    let importedAt: Date
    let lastPlayedAt: Date?

    // MIDI detail (ban-9af.2). `nil`/empty for other formats, and for rows
    // whose MIDI parse failed.
    let duration: TimeInterval?   // seconds, from the file's tempo map
    let noteCount: Int?
    let trackNames: [String]

    enum FileType: String, Codable {
        case tef
        case musicxml
        case guitarPro5 = "gp5"
        case guitarPro6 = "gpx"
        case midi = "mid"
    }

    init(
        id: Int64? = nil,
        title: String,
        artist: String? = nil,
        tuning: String? = nil,
        difficulty: Int? = nil,
        filePath: String,
        fileType: FileType,
        tags: [String] = [],
        importedAt: Date = Date(),
        lastPlayedAt: Date? = nil,
        duration: TimeInterval? = nil,
        noteCount: Int? = nil,
        trackNames: [String] = []
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.tuning = tuning
        self.difficulty = difficulty
        self.filePath = filePath
        self.fileType = fileType
        self.tags = tags
        self.importedAt = importedAt
        self.lastPlayedAt = lastPlayedAt
        self.duration = duration
        self.noteCount = noteCount
        self.trackNames = trackNames
    }
}

extension Track {
    /// The playback/scoring view of an imported `songs` row.
    ///
    /// `midi` supplies duration, note count and track names for `.mid` rows
    /// (from `MIDIImporter`); it is `nil` for other formats or when the file
    /// did not parse, leaving those fields empty. A row without a file path
    /// (not something the importer writes) yields an empty `filePath`, which
    /// `PlaybackViewModel` reports as "file not found".
    init(song: Song, midi: MIDISummary? = nil) {
        self.init(
            id: song.id,
            title: song.title,
            artist: song.artist,
            tuning: song.tuning,
            difficulty: song.difficulty,
            filePath: song.filePath ?? "",
            fileType: FileType(rawValue: song.fileFormat ?? "") ?? .midi,
            tags: Self.decodeTags(song.tags),
            importedAt: song.importedAt,
            lastPlayedAt: song.lastPlayedAt,
            duration: midi?.duration,
            noteCount: midi?.noteCount,
            trackNames: midi?.trackNames ?? [])
    }

    /// `songs.tags` is a JSON array of strings; malformed content reads as none.
    private static func decodeTags(_ json: String) -> [String] {
        guard let data = json.data(using: .utf8),
              let tags = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return tags
    }
}

/// Playback state for the current track.
enum PlaybackState: Equatable {
    case idle
    case playing(currentPosition: TimeInterval, duration: TimeInterval)
    case paused(currentPosition: TimeInterval, duration: TimeInterval)
    case stopped

    var isPlaying: Bool {
        if case .playing = self { return true }
        return false
    }

    var isPaused: Bool {
        if case .paused = self { return true }
        return false
    }
}