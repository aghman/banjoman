import Foundation

/// View model behind `ImportSheet` (ban-9af.1).
///
/// Presentation state only: the file copy and the `songs` insert happen in
/// `ImportService`. A model built without a service (the database could not be
/// opened at launch) still renders and explains why nothing can be imported.
@MainActor
@Observable
final class ImportViewModel {

    /// `true` while a batch is being imported.
    private(set) var isImporting = false

    /// Per-file outcome of the most recent batch.
    private(set) var report: ImportReport?

    /// One-line status for the sheet, e.g. “Imported “Cripple Creek”.” or
    /// “Skipped “Cripple Creek” — already in your library.”
    private(set) var message: String?

    /// Setup problem (no database) or picker failure, shown in red.
    private(set) var errorMessage: String?

    @ObservationIgnored private let service: ImportService?

    /// `true` when imports can run; `false` when the library store is missing.
    var isAvailable: Bool { service != nil }

    init(service: ImportService?) {
        self.service = service
        if service == nil {
            errorMessage = Self.unavailableMessage
        }
    }

    /// Model over the launched database and the sandbox Documents directory.
    static func live() -> ImportViewModel {
        ImportViewModel(service: ImportService.live())
    }

    /// Imports every file URL in `urls` (a drop or a file-picker selection).
    /// Non-file URLs are ignored; results land in `report` and `message`.
    func importFiles(_ urls: [URL]) async {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }
        guard let service else {
            errorMessage = Self.unavailableMessage
            return
        }

        isImporting = true
        errorMessage = nil
        let report = await service.importFiles(at: files)
        self.report = report
        self.message = report.summary
        isImporting = false
    }

    /// Records a failure that happened before the service was reached (for
    /// example the file picker reporting an error).
    func reportFailure(_ description: String) {
        errorMessage = description
    }

    private static var unavailableMessage: String {
        "The music library database could not be opened, so files cannot be imported."
    }
}
