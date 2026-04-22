import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

@MainActor
final class DefaultPasteInserter: PasteInserter {
    private enum Constants {
        static let pasteboardPropagationDelayNs: UInt64 = 50_000_000
        static let pasteboardRestoreDelayNs: UInt64 = 350_000_000
    }

    func paste(_ text: String) async -> PasteOutcome {
        guard AXIsProcessTrusted() else {
            return .unavailable
        }

        let pasteboard = NSPasteboard.general
        let snapshot = self.snapshot(of: pasteboard)
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else {
            self.restore(snapshot, to: pasteboard)
            return .unavailable
        }

        let injectedChangeCount = pasteboard.changeCount
        try? await Task.sleep(nanoseconds: Constants.pasteboardPropagationDelayNs)

        guard self.postCommandV() else {
            if pasteboard.changeCount == injectedChangeCount {
                self.restore(snapshot, to: pasteboard)
            }
            return .unavailable
        }

        try? await Task.sleep(nanoseconds: Constants.pasteboardRestoreDelayNs)
        if pasteboard.changeCount == injectedChangeCount {
            self.restore(snapshot, to: pasteboard)
        }

        return .pasted
    }

    func copyToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func postCommandV() -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        else {
            return false
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }

    private func snapshot(of pasteboard: NSPasteboard) -> PasteboardSnapshot {
        let items = (pasteboard.pasteboardItems ?? []).map { item in
            let representations = item.types.compactMap { type in
                item.data(forType: type).map { PasteboardRepresentation(type: type, data: $0) }
            }
            return PasteboardItemSnapshot(representations: representations)
        }
        return PasteboardSnapshot(items: items)
    }

    private func restore(_ snapshot: PasteboardSnapshot, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !snapshot.items.isEmpty else { return }

        let items = snapshot.items.map { snapshotItem in
            let item = NSPasteboardItem()
            for representation in snapshotItem.representations {
                item.setData(representation.data, forType: representation.type)
            }
            return item
        }
        pasteboard.writeObjects(items)
    }
}

private struct PasteboardSnapshot {
    let items: [PasteboardItemSnapshot]
}

private struct PasteboardItemSnapshot {
    let representations: [PasteboardRepresentation]
}

private struct PasteboardRepresentation {
    let type: NSPasteboard.PasteboardType
    let data: Data
}
