import Foundation

/// User-facing text for a file that could not be read from disk.
///
/// The import sheet shows this verbatim, so the user's directory layout is
/// stripped — only the file name in the surrounding sentence is meaningful.
/// Lives here rather than in one parser so every format (and `ImportService`'s
/// own read, before a format is dispatched) words the same failure the same way.
enum ReadFailureText {

    /// e.g. `"The file doesn’t exist."` — never a path.
    static func describe(_ error: Error, url: URL) -> String {
        var reason = error.localizedDescription
        let directory = url.deletingLastPathComponent().path
        if !directory.isEmpty {
            reason = reason.replacingOccurrences(of: directory, with: "")
        }
        reason = reason.trimmingCharacters(in: CharacterSet(charactersIn: " /:"))
        return reason.isEmpty ? "the file could not be read" : reason
    }
}
