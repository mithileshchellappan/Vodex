import AppKit
import Foundation

@MainActor
final class DiagnosticsExporter {
    func export(summary: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "vodex-diagnostics-\(Self.timestamp()).txt"
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        panel.title = "Export Vodex Diagnostics"

        guard panel.runModal() == .OK, let url = panel.url else { return }

        let contents = """
        === VODEX SUMMARY ===
        \(summary)

        === VODEX LOGS ===
        \(AppLogger.shared.diagnosticsLogText())
        """

        try? contents.write(to: url, atomically: true, encoding: .utf8)
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter.string(from: Date())
    }
}

