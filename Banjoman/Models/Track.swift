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

    enum FileType: String, Codable {
        case tef
        case musicxml
        case guitarPro5 = "gp5"
        case guitarPro6 = "gpx"
        case midi = "mid"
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