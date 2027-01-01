import Foundation

/// Thread-safe, owner-only (`0600`) rotating file logger for diagnosing GUI-mode issues
/// without losing `stdout`/`stderr` output. Never pass passwords, templates, or raw secrets.
public final class AppLogger: @unchecked Sendable {
    public static let shared = AppLogger()

    public static var defaultLogFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/MacFaceUnlock", isDirectory: true)
            .appendingPathComponent("app.log")
    }

    public let logFileURL: URL
    public let backupLogFileURL: URL
    public let maxBytes: Int

    private let lock = NSLock()
    private let formatter: ISO8601DateFormatter

    public init(logFileURL: URL? = nil, maxBytes: Int = 512 * 1024) {
        let url = logFileURL ?? Self.defaultLogFileURL
        self.logFileURL = url
        self.backupLogFileURL = url.deletingLastPathComponent()
            .appendingPathComponent(url.lastPathComponent + ".1")
        self.maxBytes = max(1024, maxBytes)
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.formatter = f
    }

    public func log(category: String, _ message: String, toStderr: Bool = false) {
        let sanitized = message
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " | ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let ts = formatter.string(from: Date())
        let line = "\(ts) [\(category)] \(sanitized)\n"

        if toStderr {
            fputs("[\(category)] \(sanitized)\n", stderr)
        }

        lock.lock()
        defer { lock.unlock() }
        appendLineLocked(line)
    }

    private func appendLineLocked(_ line: String) {
        let fm = FileManager.default
        let dir = logFileURL.deletingLastPathComponent()

        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }

        guard let data = line.data(using: .utf8) else { return }

        if let attrs = try? fm.attributesOfItem(atPath: logFileURL.path),
           let size = attrs[.size] as? NSNumber,
           size.intValue + data.count > maxBytes
        {
            try? fm.removeItem(at: backupLogFileURL)
            try? fm.moveItem(at: logFileURL, to: backupLogFileURL)
        }

        if !fm.fileExists(atPath: logFileURL.path) {
            fm.createFile(
                atPath: logFileURL.path,
                contents: data,
                attributes: [.posixPermissions: 0o600]
            )
            return
        }

        if let handle = try? FileHandle(forWritingTo: logFileURL) {
            defer { try? handle.close() }
            do {
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } catch {
                // Best-effort diagnostic logging must not crash the app.
            }
        }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: logFileURL.path)
    }
}
