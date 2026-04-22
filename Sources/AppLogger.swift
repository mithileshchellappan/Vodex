import Foundation
import OSLog

final class AppLogger: @unchecked Sendable {
    static let shared = AppLogger()

    enum Level {
        case info
        case error
    }

    private let subsystem = "com.mithilesh.Vodex"
    private let queue = DispatchQueue(label: "Vodex.LogQueue")
    private let fileURL: URL

    private init(fileManager: FileManager = .default) {
        let logsDirectory = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library")
            .appendingPathComponent("Caches")
            .appendingPathComponent("Vodex")
            .appendingPathComponent("Logs")
        try? fileManager.createDirectory(at: logsDirectory, withIntermediateDirectories: true)
        self.fileURL = logsDirectory.appendingPathComponent("vodex.log")
    }

    func log(_ level: Level, category: String, _ message: String) {
        let logger = Logger(subsystem: self.subsystem, category: category)
        switch level {
        case .info:
            logger.info("\(message, privacy: .public)")
        case .error:
            logger.error("\(message, privacy: .public)")
        }

        let stamp = ISO8601DateFormatter().string(from: Date())
        self.queue.async {
            let line = "[\(stamp)] [\(category)] \(message)\n"
            if let data = line.data(using: .utf8) {
                if FileManager.default.fileExists(atPath: self.fileURL.path) {
                    if let handle = try? FileHandle(forWritingTo: self.fileURL) {
                        defer { try? handle.close() }
                        _ = try? handle.seekToEnd()
                        try? handle.write(contentsOf: data)
                    }
                } else {
                    try? data.write(to: self.fileURL, options: .atomic)
                }
            }
        }
    }

    func diagnosticsLogText() -> String {
        self.queue.sync {
            (try? String(contentsOf: self.fileURL, encoding: .utf8)) ?? ""
        }
    }
}
