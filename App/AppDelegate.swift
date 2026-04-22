import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let sessionController = SessionController()
    private var statusItemController: StatusItemController?
    private var onboardingWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = notification
        self.statusItemController = StatusItemController(sessionController: self.sessionController)
        self.sessionController.openSettingsHandler = { [weak self] in
            self?.openSettingsScene()
        }
        self.sessionController.openOnboardingHandler = { [weak self] in
            self?.showOnboardingWindow()
        }

        self.sessionController.startup()
        if !self.sessionController.onboardingComplete {
            self.showOnboardingWindow()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        _ = notification
        self.sessionController.prepareForTermination()
    }

    func openSettingsScene() {
        NSApp.activate(ignoringOtherApps: true)
        NotificationCenter.default.post(name: .vodexOpenSettings, object: nil)
    }

    func showOnboardingWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = self.onboardingWindow {
            window.makeKeyAndOrderFront(nil)
            return
        }

        let view = OnboardingView(sessionController: self.sessionController) { [weak self] in
            self?.onboardingWindow?.close()
            self?.onboardingWindow = nil
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 760),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        self.configureAuxiliaryWindow(window)
        window.title = "Vodex Setup"
        window.contentView = NSHostingView(rootView: view)
        window.center()
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        self.onboardingWindow = window

        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.onboardingWindow = nil
            }
        }
    }

    private func configureAuxiliaryWindow(_ window: NSWindow) {
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = false
        window.toolbarStyle = .automatic
        window.isMovableByWindowBackground = false
    }
}
