import SwiftUI
import UniformTypeIdentifiers

/// Import sheet: drag-and-drop well plus a file picker (ban-9af.1).
///
/// Both entry points hand file URLs to `ImportViewModel`, which copies each
/// file into the library and inserts one `songs` row. Duplicates are refused
/// with a message naming the song already in the library.
struct ImportSheet: View {
    let model: ImportViewModel

    @Environment(\.dismiss) private var dismiss
    @State private var isTargeted = false
    @State private var isPickerPresented = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Import Music")
                    .font(.title2)
                    .foregroundColor(Color(hex: "E6E6E6"))
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }

            dropZone

            if model.isImporting {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Importing…")
                        .foregroundColor(Color(hex: "9A9A9A"))
                }
            }

            if let message = model.message {
                Text(message)
                    .foregroundColor(Color(hex: "E6E6E6"))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let error = model.errorMessage {
                Text(error)
                    .foregroundColor(Color(hex: "F44336"))
                    .fixedSize(horizontal: false, vertical: true)
            }

            resultsList

            HStack {
                Button("Choose Files…") { isPickerPresented = true }
                    .disabled(model.isImporting || !model.isAvailable)
                Spacer()
                Text("Supported: \(ImportFormat.supportedDescription)")
                    .font(.caption)
                    .foregroundColor(Color(hex: "9A9A9A"))
            }
        }
        .padding(20)
        .frame(width: 520, height: 440, alignment: .topLeading)
        .background(Color(hex: "1E1E1E"))
        .fileImporter(
            isPresented: $isPickerPresented,
            allowedContentTypes: Self.allowedContentTypes,
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                Task { await model.importFiles(urls) }
            case .failure(let error):
                model.reportFailure(error.localizedDescription)
            }
        }
    }

    // MARK: - Drop well

    private var dropZone: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.and.arrow.down.on.square")
                .font(.system(size: 28))
            Text("Drop .tef, .musicxml, .gp5, or .mid files here")
                .font(.callout)
            Text("Files are copied into your Banjoman library")
                .font(.caption)
                .foregroundColor(Color(hex: "9A9A9A"))
        }
        .foregroundColor(isTargeted ? Color(hex: "F5A623") : Color(hex: "E6E6E6"))
        .frame(maxWidth: .infinity, minHeight: 140)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(hex: "2A2A2A")))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    isTargeted ? Color(hex: "F5A623") : Color(hex: "8B5A2B").opacity(0.7),
                    style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
        .dropDestination(for: URL.self) { urls, _ in
            Task { await model.importFiles(urls) }
            return true
        } isTargeted: { targeted in
            isTargeted = targeted
        }
        .accessibilityLabel("Drop music files to import")
    }

    // MARK: - Results

    @ViewBuilder
    private var resultsList: some View {
        if let report = model.report, !report.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(report.imported, id: \.source) { row in
                        resultRow(
                            symbol: "checkmark.circle.fill",
                            color: "4CAF50",
                            title: row.song.title,
                            detail: "Imported as \(row.song.fileFormat ?? "song")")
                    }
                    ForEach(report.duplicates, id: \.source) { row in
                        resultRow(
                            symbol: "exclamationmark.triangle.fill",
                            color: "FFC107",
                            title: row.source.lastPathComponent,
                            detail: "Already in your library as “\(row.existingTitle)”")
                    }
                    ForEach(report.failures, id: \.source) { row in
                        resultRow(
                            symbol: "xmark.circle.fill",
                            color: "F44336",
                            title: row.source.lastPathComponent,
                            detail: row.message)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 130)
        }
    }

    private func resultRow(symbol: String, color: String, title: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundColor(Color(hex: color))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .foregroundColor(Color(hex: "E6E6E6"))
                Text(detail)
                    .font(.caption)
                    .foregroundColor(Color(hex: "9A9A9A"))
            }
            Spacer(minLength: 0)
        }
    }

    /// Content types shown in the picker: every accepted extension that the
    /// system knows how to map to a `UTType`.
    static var allowedContentTypes: [UTType] {
        ImportFormat.supportedExtensions
            .compactMap { UTType(filenameExtension: $0) }
    }
}
