import Foundation

/// Owns where imported media files live on disk and how their path is
/// recorded in `songs.file_path`.
///
/// Files are stored inside the app's Documents directory under `Imports/`,
/// named after the SHA-256 of their bytes: `Imports/<hash>.<ext>`. That makes
/// the stored path deterministic per file content, which is what lets the
/// importer detect duplicates from `songs.file_path` alone (no extra column
/// and no schema migration).
///
/// Paths in the database are relative to the Documents directory, so the
/// container can move (sandbox, test host) without invalidating rows.
struct LibraryFileStore: Sendable {

    /// Subdirectory of Documents that holds imported media.
    static let importsFolderName = "Imports"

    /// Documents directory: the sandbox container in the app, a temp directory
    /// in tests and previews.
    let documentsDirectory: URL

    init(documentsDirectory: URL) {
        self.documentsDirectory = documentsDirectory
    }

    /// The store rooted at the user's Documents directory, created if needed.
    static func documents(fileManager: FileManager = .default) throws -> LibraryFileStore {
        let documents = try fileManager.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true)
        return LibraryFileStore(documentsDirectory: documents)
    }

    var importsDirectory: URL {
        documentsDirectory.appendingPathComponent(Self.importsFolderName, isDirectory: true)
    }

    /// `Imports/<hash>.<ext>`, the path stored in `songs.file_path`.
    func relativePath(hash: String, fileExtension: String) -> String {
        let ext = fileExtension.lowercased()
        let name = ext.isEmpty ? hash : "\(hash).\(ext)"
        return "\(Self.importsFolderName)/\(name)"
    }

    /// Absolute location of a path relative to Documents.
    func url(forRelativePath path: String) -> URL {
        documentsDirectory.appendingPathComponent(path, isDirectory: false)
    }

    func fileExists(atRelativePath path: String, fileManager: FileManager = .default) -> Bool {
        fileManager.fileExists(atPath: url(forRelativePath: path).path)
    }

    /// Copies `source` to `path`, creating `Imports/` when needed. An existing
    /// file at the destination is replaced: the name is a content hash, so it
    /// can only be the same bytes (an orphan left by an earlier failed row
    /// insert, or a re-import after the row was deleted).
    func copy(from source: URL, toRelativePath path: String, fileManager: FileManager = .default) throws {
        let destination = url(forRelativePath: path)
        try fileManager.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.copyItem(at: source, to: destination)
    }

    /// Deletes a stored file; missing files are not an error.
    func remove(relativePath path: String, fileManager: FileManager = .default) throws {
        let fileURL = url(forRelativePath: path)
        guard fileManager.fileExists(atPath: fileURL.path) else { return }
        try fileManager.removeItem(at: fileURL)
    }
}
