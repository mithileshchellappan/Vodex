import AppKit
import Combine
import Foundation

@MainActor
final class StatusItemController: NSObject {
    private static let baseImage = StatusItemController.makeBaseImage()
    private static let defaultMicrophoneMenuID = "__vodex_default_microphone__"

    private let sessionController: SessionController
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var cancellable: AnyCancellable?

    init(sessionController: SessionController) {
        self.sessionController = sessionController
        super.init()
        self.configureButton()
        self.cancellable = sessionController.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async {
                self?.refresh()
            }
        }
        self.refresh()
    }

    private func configureButton() {
        guard let button = self.statusItem.button else { return }
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
    }

    private func refresh() {
        self.updateButton()
        self.statusItem.menu = self.buildMenu()
    }

    private func updateButton() {
        guard let button = self.statusItem.button else { return }
        button.title = ""
        button.image = Self.baseImage
        button.toolTip = self.sessionController.menuStatusText
        button.appearsDisabled = self.shouldDimStatusIcon
    }

    private var shouldDimStatusIcon: Bool {
        guard self.sessionController.onboardingComplete else { return true }
        switch self.sessionController.sessionState {
        case .recording, .transcribing:
            return false
        case .idle, .success, .nothingTranscribed, .error:
            return true
        }
    }

    private static func makeBaseImage() -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium, scale: .small)
        guard let symbol = NSImage(
            systemSymbolName: "waveform.path",
            accessibilityDescription: "Vodex"
        )?.withSymbolConfiguration(configuration) else {
            return nil
        }

        let canvasSize = NSSize(width: 18, height: 18)
        let image = NSImage(size: canvasSize)
        image.lockFocus()
        defer { image.unlockFocus() }

        let symbolRect = NSRect(
            x: (canvasSize.width - symbol.size.width) / 2,
            y: ((canvasSize.height - symbol.size.height) / 2) + 0.5,
            width: symbol.size.width,
            height: symbol.size.height
        )
        symbol.draw(in: symbolRect)
        image.isTemplate = true
        return image
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        let statusItem = NSMenuItem(title: self.sessionController.menuStatusText, action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        menu.addItem(statusItem)

        let authItem = NSMenuItem(title: "Auth: \(self.sessionController.authStatus.title)", action: nil, keyEquivalent: "")
        authItem.isEnabled = false
        menu.addItem(authItem)

        menu.addItem(.separator())

        if !self.sessionController.onboardingComplete {
            menu.addItem(withTitle: "Complete Setup", action: #selector(openOnboarding), keyEquivalent: "")
        } else {
            let settingsItem = NSMenuItem(title: "Open Settings", action: #selector(openSettings), keyEquivalent: "")
            settingsItem.target = self
            menu.addItem(settingsItem)
        }

        menu.addItem(self.buildMicrophoneMenuItem())
        menu.addItem(.separator())

        let copyItem = NSMenuItem(title: "Copy Last Transcript", action: #selector(copyLastTranscript), keyEquivalent: "")
        copyItem.isEnabled = !self.sessionController.lastTranscript.isEmpty
        menu.addItem(copyItem)
        menu.addItem(withTitle: "Recheck Backend", action: #selector(recheckBackend), keyEquivalent: "")
        menu.addItem(withTitle: "Export Diagnostics", action: #selector(exportDiagnostics), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Vodex", action: #selector(quit), keyEquivalent: "q")

        for item in menu.items {
            item.target = self
        }
        return menu
    }

    private func buildMicrophoneMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Microphone Source", action: nil, keyEquivalent: "")
        item.submenu = self.buildMicrophoneSubmenu()
        return item
    }

    private func buildMicrophoneSubmenu() -> NSMenu {
        let menu = NSMenu(title: "Microphone Source")

        let systemDefaultItem = NSMenuItem(
            title: "System Default",
            action: #selector(selectMicrophone(_:)),
            keyEquivalent: ""
        )
        systemDefaultItem.target = self
        systemDefaultItem.representedObject = Self.defaultMicrophoneMenuID
        systemDefaultItem.state = self.sessionController.selectedMicrophoneID == nil ? .on : .off
        menu.addItem(systemDefaultItem)

        if !self.sessionController.availableMicrophones.isEmpty {
            menu.addItem(.separator())

            for device in self.sessionController.availableMicrophones {
                let item = NSMenuItem(
                    title: device.name,
                    action: #selector(selectMicrophone(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = device.id
                item.state = self.sessionController.selectedMicrophoneID == device.id ? .on : .off
                menu.addItem(item)
            }
        } else {
            let unavailableItem = NSMenuItem(title: "No microphones found", action: nil, keyEquivalent: "")
            unavailableItem.isEnabled = false
            menu.addItem(unavailableItem)
        }

        menu.addItem(.separator())

        let refreshItem = NSMenuItem(title: "Refresh Microphones", action: #selector(refreshMicrophones), keyEquivalent: "")
        refreshItem.target = self
        menu.addItem(refreshItem)
        return menu
    }

    @objc private func openOnboarding() {
        self.sessionController.openOnboarding()
    }

    @objc private func openSettings() {
        self.sessionController.openSettings()
    }

    @objc private func selectMicrophone(_ sender: NSMenuItem) {
        let selectedID = sender.representedObject as? String
        if selectedID == Self.defaultMicrophoneMenuID {
            self.sessionController.setSelectedMicrophoneID(nil)
        } else {
            self.sessionController.setSelectedMicrophoneID(selectedID)
        }
    }

    @objc private func refreshMicrophones() {
        self.sessionController.refreshAvailableMicrophones()
    }

    @objc private func copyLastTranscript() {
        self.sessionController.copyLastTranscript()
    }

    @objc private func recheckBackend() {
        Task { await self.sessionController.recheckBackend() }
    }

    @objc private func exportDiagnostics() {
        self.sessionController.exportDiagnostics()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
