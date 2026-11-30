import Foundation

/// File formats the importer accepts, detected from the file extension.
///
/// `rawValue` is the canonical value written to `songs.file_format`:
/// `"tef"`, `"musicxml"`, `"gp5"`, `"mid"` (see ARCHITECTURE.md). Guitar Pro
/// files keep their own extension on disk (`Catalog.gpx` stays `.gpx`) but
/// both `.gp5` and `.gpx` record `"gp5"` as the format.
enum ImportFormat: String, CaseIterable, Sendable {
    case tef
    case musicXML = "musicxml"
    case guitarPro = "gp5"
    case midi = "mid"

    /// Lowercase extensions (no leading dot) that map to this format.
    var fileExtensions: [String] {
        switch self {
        case .tef: return ["tef"]
        case .musicXML: return ["musicxml", "xml"]
        case .guitarPro: return ["gp5", "gpx"]
        case .midi: return ["mid", "midi"]
        }
    }

    /// Human-readable name shown in the import sheet.
    var displayName: String {
        switch self {
        case .tef: return "TablEdit"
        case .musicXML: return "MusicXML"
        case .guitarPro: return "Guitar Pro"
        case .midi: return "MIDI"
        }
    }

    /// The format for a file extension, case-insensitively; `nil` when the
    /// extension is not supported.
    static func detect(fileExtension: String) -> ImportFormat? {
        let normalized = fileExtension.lowercased()
        return allCases.first { $0.fileExtensions.contains(normalized) }
    }

    /// Every accepted extension, in format order.
    static var supportedExtensions: [String] {
        allCases.flatMap(\.fileExtensions)
    }

    /// One line naming the accepted formats, used in error and helper text.
    static var supportedDescription: String {
        ".tef, .musicxml, .gp5, .mid"
    }
}
