import Foundation
import os

enum DiagnosticLevel: String, Codable, CaseIterable, Sendable {
    case debug
    case info
    case notice
    case warning
    case error

    var osLogType: OSLogType {
        switch self {
        case .debug: return .debug
        case .info: return .info
        case .notice: return .default
        case .warning: return .error
        case .error: return .fault
        }
    }
}

struct DiagnosticEntry: Codable, Equatable, Sendable {
    var at: Date
    var level: DiagnosticLevel
    var process: String
    var category: String
    var message: String
}

/// Developer diagnostics: a bounded, rotating, local-only log.
///
/// * Off by default. While off, nothing is written to disk.
/// * Shared by the app and its extensions through the App Group.
/// * Bounded: two files of at most `maxFileBytes` each.
/// * Never transmitted. The only way out is the user-initiated share sheet.
///
/// Callers must only pass developer-authored, sanitized text. By convention
/// (enforced in review, see CONTRIBUTING.md) a log message never contains a
/// PIN, an application token, a schedule's name or times, free-form user text,
/// or anything exchanged with the on-device language model.
final class DiagnosticsLog {
    static let maxFileBytes = 256 * 1024
    static let maxMessageLength = 300
    static let subsystem = "app.scrollvow"

    private let directory: StateDirectory?
    private let process: String

    init(directory: StateDirectory?, process: String) {
        self.directory = directory
        self.process = process
    }

    private var markerURL: URL? {
        directory?.root.appendingPathComponent("diagnostics.enabled")
    }

    var isEnabled: Bool {
        guard let markerURL else { return false }
        return FileManager.default.fileExists(atPath: markerURL.path)
    }

    func setEnabled(_ enabled: Bool) {
        guard let directory, let markerURL else { return }
        if enabled {
            try? directory.prepare()
            try? Data().write(to: markerURL, options: StateDirectory.writeOptions)
        } else {
            try? FileManager.default.removeItem(at: markerURL)
            clear()
        }
    }

    func clear() {
        guard let directory else { return }
        try? FileManager.default.removeItem(at: directory.diagnosticsURL)
        try? FileManager.default.removeItem(at: directory.diagnosticsRotatedURL)
    }

    func log(_ level: DiagnosticLevel, _ category: String, _ message: String) {
        let sanitized = DiagnosticsLog.sanitize(message)
        let logger = Logger(subsystem: DiagnosticsLog.subsystem, category: category)
        logger.log(level: level.osLogType, "\(sanitized, privacy: .public)")

        guard isEnabled, let directory else { return }
        let entry = DiagnosticEntry(
            at: Date(),
            level: level,
            process: process,
            category: category,
            message: sanitized
        )
        guard var line = try? SVCoding.encoder().encode(entry) else { return }
        line.append(0x0A)
        append(line, in: directory)
    }

    /// Everything currently on disk, oldest first, as plain text.
    func exportText() -> String {
        guard let directory else { return "" }
        var lines: [String] = []
        for url in [directory.diagnosticsRotatedURL, directory.diagnosticsURL] {
            guard let data = try? Data(contentsOf: url),
                  let text = String(data: data, encoding: .utf8) else { continue }
            for rawLine in text.split(separator: "\n") {
                guard let lineData = rawLine.data(using: .utf8),
                      let entry = try? SVCoding.decoder().decode(DiagnosticEntry.self, from: lineData) else {
                    continue
                }
                lines.append(DiagnosticsLog.render(entry))
            }
        }
        return lines.joined(separator: "\n")
    }

    static func render(_ entry: DiagnosticEntry) -> String {
        let formatter = ISO8601DateFormatter()
        let stamp = formatter.string(from: entry.at)
        return "\(stamp) [\(entry.level.rawValue)] \(entry.process)/\(entry.category): \(entry.message)"
    }

    /// Single line, bounded length. Defence in depth only: the real guarantee
    /// is that sensitive values are never passed in.
    static func sanitize(_ message: String) -> String {
        let singleLine = message
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        if singleLine.count > maxMessageLength {
            return String(singleLine.prefix(maxMessageLength)) + "..."
        }
        return singleLine
    }

    private func append(_ line: Data, in directory: StateDirectory) {
        let url = directory.diagnosticsURL
        let fileManager = FileManager.default

        if let attributes = try? fileManager.attributesOfItem(atPath: url.path),
           let size = attributes[.size] as? NSNumber,
           size.intValue + line.count > DiagnosticsLog.maxFileBytes {
            try? fileManager.removeItem(at: directory.diagnosticsRotatedURL)
            try? fileManager.moveItem(at: url, to: directory.diagnosticsRotatedURL)
        }

        if fileManager.fileExists(atPath: url.path), let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
        } else {
            try? directory.prepare()
            try? line.write(to: url, options: StateDirectory.writeOptions)
        }
    }
}
