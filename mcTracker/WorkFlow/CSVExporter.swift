import Foundation

/// Writes a list of `FocusEvent` rows to a single CSV file. Standalone so
/// callers can hand any filtered subset (e.g. "events matching the current
/// Explorer filters") to the user via NSSavePanel without coupling to the
/// dashboard's query layer.
enum CSVExporter {
    /// CSV column order matches the in-app Events table for predictability.
    static let columns: [String] = [
        "id", "timestamp", "bundleIdentifier", "appName",
        "windowTitle", "browserURL", "duration",
        "category", "project", "platform", "language"
    ]

    static func write(_ events: [FocusEvent], to url: URL) throws {
        var output = columns.joined(separator: ",") + "\n"

        let isoFmt = ISO8601DateFormatter()
        isoFmt.formatOptions = [.withInternetDateTime]

        for event in events {
            let cells: [String] = [
                event.id.map(String.init) ?? "",
                isoFmt.string(from: event.timestamp),
                event.bundleIdentifier,
                event.appName,
                event.windowTitle ?? "",
                event.browserURL ?? "",
                event.duration.map { String(format: "%.3f", $0) } ?? "",
                event.category ?? "",
                event.project ?? "",
                event.platform ?? "",
                event.language ?? ""
            ]
            output += cells.map(escape).joined(separator: ",") + "\n"
        }

        try output.data(using: .utf8)?.write(to: url, options: .atomic)
    }

    /// Escapes a single CSV cell per RFC 4180 — double any internal quotes
    /// and wrap the whole field in quotes if it contains a delimiter,
    /// quote, newline, or carriage return.
    static func escape(_ s: String) -> String {
        let needsQuoting = s.contains(",") || s.contains("\"") || s.contains("\n") || s.contains("\r")
        let escaped = s.replacingOccurrences(of: "\"", with: "\"\"")
        return needsQuoting ? "\"\(escaped)\"" : escaped
    }
}
