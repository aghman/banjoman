import CryptoKit
import Foundation

/// Metadata written into the `songs` row for an imported file.
///
/// Format parsers (ban-9af.2 … ban-9af.5) produce richer metadata and pass it
/// to `ImportService.importFile(at:metadata:)`; without it the importer falls
/// back to `from(fileName:)`.
struct ImportMetadata: Sendable, Equatable {
    var title: String
    var artist: String?
    var tuning: String?
    var difficulty: Int?

    init(title: String, artist: String? = nil, tuning: String? = nil, difficulty: Int? = nil) {
        self.title = title
        self.artist = artist
        self.tuning = tuning
        self.difficulty = difficulty
    }

    /// Derives metadata from a file name: `"Bela Fleck - Big Country.mid"`
    /// becomes artist "Bela Fleck", title "Big Country"; a bare name becomes
    /// the title. The extension is ignored.
    static func from(fileName: String) -> ImportMetadata {
        let stem = (fileName as NSString).deletingPathExtension
        let trimmed = stem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ImportMetadata(title: "Untitled")
        }
        if let separator = trimmed.range(of: " - ") {
            let artist = trimmed[..<separator.lowerBound].trimmingCharacters(in: .whitespaces)
            let title = trimmed[separator.upperBound...].trimmingCharacters(in: .whitespaces)
            if !artist.isEmpty, !title.isEmpty {
                return ImportMetadata(title: title, artist: artist)
            }
        }
        return ImportMetadata(title: trimmed)
    }
}

/// Why an import did not produce a `songs` row. Every case carries a message
/// meant to be shown to the user as-is (see `errorDescription`).
enum ImportError: LocalizedError, Equatable {
    /// The file extension is not one of `ImportFormat.supportedDescription`.
    case unsupportedFormat(fileExtension: String)
    /// The source file could not be read (missing, unreadable, …).
    case unreadableFile(name: String, reason: String)
    /// The same bytes are already in the library, as `title`.
    case duplicate(title: String)
    /// Copying or recording the file failed.
    case storage(reason: String)

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let fileExtension):
            let subject = fileExtension.isEmpty ? "That file" : "“\(fileExtension)” files"
            return "\(subject) cannot be imported. Supported formats: \(ImportFormat.supportedDescription)."
        case .unreadableFile(let name, let reason):
            return "“\(name)” could not be read: \(reason)"
        case .duplicate(let title):
            return "“\(title)” is already in your library."
        case .storage(let reason):
            return "The song could not be saved: \(reason)"
        }
    }
}

/// One file that produced a `songs` row.
struct ImportedSong: Sendable, Equatable {
    let source: URL
    let song: Song
    /// Duration/tempo/track detail for a `.mid` file; `nil` for other formats
    /// and for `.mid` files CoreAudio could not parse (the row is still
    /// imported — the player reports the failure when it tries to load it).
    let midi: MIDISummary?

    init(source: URL, song: Song, midi: MIDISummary? = nil) {
        self.source = source
        self.song = song
        self.midi = midi
    }
}

/// One file refused because its content is already in the library.
struct DuplicateImport: Sendable, Equatable {
    let source: URL
    let existingTitle: String
}

/// One file that could not be imported for any other reason.
struct FailedImport: Sendable, Equatable {
    let source: URL
    let message: String
}

/// Outcome of a batch import (a drop or a multi-file picker selection).
/// Per-file detail lives in the three arrays; `summary` is the one-line status
/// shown in the import sheet.
struct ImportReport: Sendable, Equatable {
    var imported: [ImportedSong] = []
    var duplicates: [DuplicateImport] = []
    var failures: [FailedImport] = []

    var isEmpty: Bool {
        imported.isEmpty && duplicates.isEmpty && failures.isEmpty
    }

    var summary: String {
        guard !isEmpty else { return "No files were imported." }

        var parts: [String] = []
        switch imported.count {
        case 0:
            break
        case 1:
            parts.append("Imported “\(imported[0].song.title)”.")
        default:
            parts.append("Imported \(imported.count) songs.")
        }
        if let only = duplicates.first, duplicates.count == 1 {
            parts.append("Skipped “\(only.existingTitle)” — already in your library.")
        } else if duplicates.count > 1 {
            parts.append("Skipped \(duplicates.count) duplicates already in your library.")
        }
        if let only = failures.first, failures.count == 1 {
            parts.append("1 file could not be imported: \(only.message)")
        } else if failures.count > 1 {
            parts.append("\(failures.count) files could not be imported.")
        }
        return parts.joined(separator: " ")
    }
}

/// Turns dropped/picked files into library rows (ban-9af.1).
///
/// For each file it: detects the format from the extension, hashes the bytes,
/// refuses content that is already in the library, copies the file into
/// `Documents/Imports/` and inserts one `songs` row. The copy happens before
/// the insert and is removed again if the insert fails, so the folder never
/// accumulates files with no row.
///
/// The actor serializes imports, so two drops of the same file cannot both
/// pass the duplicate check.
actor ImportService {

    private let repository: SongRepository
    private let fileStore: LibraryFileStore
    private let fileManager: FileManager

    init(repository: SongRepository, fileStore: LibraryFileStore, fileManager: FileManager = .default) {
        self.repository = repository
        self.fileStore = fileStore
        self.fileManager = fileManager
    }

    /// Service over the database opened at launch and the sandbox Documents
    /// directory, or `nil` when either is unavailable.
    static func live(fileManager: FileManager = .default) -> ImportService? {
        guard let repository = SongRepository.live(),
              let store = try? LibraryFileStore.documents(fileManager: fileManager) else {
            return nil
        }
        return ImportService(repository: repository, fileStore: store, fileManager: fileManager)
    }

    // MARK: - Import

    /// Imports one file and returns the stored song.
    ///
    /// - Parameters:
    ///   - url: a local file URL to copy into the library.
    ///   - metadata: title/artist/tuning to record; when `nil`, derived from
    ///     the file name.
    /// - Throws: `ImportError` for unsupported types, unreadable files,
    ///   duplicates and storage failures.
    @discardableResult
    func importFile(at url: URL, metadata: ImportMetadata? = nil) async throws -> Song {
        try await importFileWithDetails(at: url, metadata: metadata).song
    }

    /// `importFile` plus the `.mid` summary that `importFiles` reports
    /// (ban-9af.2). The parse is best-effort: a `.mid` CoreAudio cannot read is
    /// still stored, so the library lists what the user dropped and playback
    /// surfaces the real error. `nil` for every other format.
    private func importFileWithDetails(
        at url: URL,
        metadata: ImportMetadata?
    ) async throws -> (song: Song, midi: MIDISummary?) {
        let fileExtension = url.pathExtension.lowercased()
        guard let format = ImportFormat.detect(fileExtension: fileExtension) else {
            throw ImportError.unsupportedFormat(fileExtension: fileExtension)
        }

        // Guitar Pro 5 (ban-9af.4): the parser caps the file it will copy out of
        // `Data`, so check the size on disk first — an oversized file renamed
        // `.gp5` is then refused without being read at all.
        if format == .guitarPro,
           let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           size > GuitarProParser.maximumFileSize {
            throw GuitarProError.malformed(
                name: url.lastPathComponent,
                detail: "the file is too large (\(size) bytes; the limit is \(GuitarProParser.maximumFileSize))")
        }

        // TablEdit 3 (ban-9af.5): the parse is required too — the score metadata
        // and tuning come from the file, so bytes that are not a readable TEF
        // are refused with the parser's named error.
        if format == .tef,
           let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           size > TefParser.maximumFileSize {
            throw TefError.malformed(
                name: url.lastPathComponent,
                detail: "the file is too large (\(size) bytes; the limit is \(TefParser.maximumFileSize))")
        }

        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw ImportError.unreadableFile(
                name: url.lastPathComponent,
                // The import sheet shows this verbatim; strip the user's path.
                reason: ReadFailureText.describe(error, url: url))
        }

        var midi: MIDISummary?
        if format == .midi {
            midi = try? MIDIImporter.analyze(data: data, name: url.lastPathComponent)
        }

        // Guitar Pro 5 (ban-9af.4): the parse is required, unlike MIDI. The
        // header is where the title, artist and tuning come from, so a file
        // that is not readable GP5 is refused with the parser's named error
        // instead of becoming a row with nothing but a file name.
        var guitarPro: GuitarProSummary?
        if format == .guitarPro {
            guitarPro = try GuitarProParser.analyze(data: data, name: url.lastPathComponent)
        }

        // TablEdit 3 (ban-9af.5): same rule — the title, composer and tuning
        // come from the score, so the file is parsed before the row is built.
        var tablEdit: TefSummary?
        if format == .tef {
            tablEdit = try TefParser.analyze(data: data, name: url.lastPathComponent)
        }

        let relativePath = fileStore.relativePath(
            hash: Self.sha256Hex(of: data),
            fileExtension: fileExtension)

        // The stored name is the content hash, so a row for this path means the
        // same bytes are already in the library.
        if let existing = try await existingSong(atRelativePath: relativePath) {
            throw ImportError.duplicate(title: existing.title)
        }

        do {
            try fileStore.copy(from: url, toRelativePath: relativePath, fileManager: fileManager)
        } catch {
            throw ImportError.storage(reason: error.localizedDescription)
        }

        let details = metadata
            ?? tablEdit?.importMetadata(fileName: url.lastPathComponent)
            ?? guitarPro?.importMetadata(fileName: url.lastPathComponent)
            ?? ImportMetadata.from(fileName: url.lastPathComponent)
        let song = Song(
            title: details.title,
            artist: details.artist,
            tuning: details.tuning,
            difficulty: details.difficulty,
            filePath: relativePath,
            fileFormat: format.rawValue,
            importedAt: Date(),
            tags: "[]")

        do {
            let inserted = try await repository.add(song)
            return (inserted, midi)
        } catch {
            // Do not leave a copied file behind when the row cannot be written.
            try? fileStore.remove(relativePath: relativePath, fileManager: fileManager)
            throw ImportError.storage(reason: error.localizedDescription)
        }
    }

    /// Imports many files (a drop or picker selection). Never throws: each
    /// failure lands in the report so one bad file cannot abort the batch.
    func importFiles(at urls: [URL]) async -> ImportReport {
        var report = ImportReport()
        for url in urls where url.isFileURL {
            do {
                let result = try await importFileWithDetails(at: url, metadata: nil)
                report.imported.append(
                    ImportedSong(source: url, song: result.song, midi: result.midi))
            } catch let error as ImportError {
                switch error {
                case .duplicate(let title):
                    report.duplicates.append(DuplicateImport(source: url, existingTitle: title))
                default:
                    report.failures.append(
                        FailedImport(source: url, message: error.localizedDescription))
                }
            } catch {
                report.failures.append(
                    FailedImport(source: url, message: error.localizedDescription))
            }
        }
        return report
    }

    // MARK: - Helpers

    private func existingSong(atRelativePath path: String) async throws -> Song? {
        do {
            return try await repository.song(withFilePath: path)
        } catch {
            throw ImportError.storage(reason: error.localizedDescription)
        }
    }

    /// Lowercase hex SHA-256 of `data` — the file's identity for deduplication.
    nonisolated static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
