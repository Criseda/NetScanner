import NetScannerKit
import SwiftUI
import UniformTypeIdentifiers

/// Scan results as a CSV file, for `fileExporter`.
struct CSVDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText]

    var text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        text = configuration.file.regularFileContents.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

extension View {
    /// Asks where to save `document` once it is set, and says why when it
    /// could not be saved.
    func csvExporter(_ document: Binding<CSVDocument?>, defaultFilename: String) -> some View {
        modifier(CSVExporter(document: document, defaultFilename: defaultFilename))
    }
}

private struct CSVExporter: ViewModifier {
    @Binding var document: CSVDocument?
    let defaultFilename: String
    @State private var failureReason: String?

    func body(content: Content) -> some View {
        content
            .fileExporter(
                isPresented: Binding(get: { document != nil }, set: { if !$0 { document = nil } }),
                document: document, contentType: .commaSeparatedText,
                defaultFilename: defaultFilename
            ) { result in
                failureReason = ResultExport.failureReason(result)
            }
            // The document can outlive the screen. Left set, an unfinished
            // export would come back with old results on the next visit.
            .onDisappear { document = nil }
            .alert(
                "The File Was Not Saved",
                isPresented: Binding(get: { failureReason != nil }, set: { if !$0 { failureReason = nil } }),
                presenting: failureReason
            ) { _ in
                Button("OK") {}
            } message: { reason in
                Text(reason)
            }
    }
}
