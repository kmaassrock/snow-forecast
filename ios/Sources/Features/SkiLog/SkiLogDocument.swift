import SwiftUI
import UniformTypeIdentifiers

/// The Export file, in the web app's JSON, so a log moves both ways.
struct SkiLogDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }

    /// "ski-days-2026-12-23.json", by the phone's date.
    static func filename(now: Date) -> String { "ski-days-\(WebMath.nowLocalHour(TimeZone.current.identifier, now: now).prefix(10)).json" }
}
