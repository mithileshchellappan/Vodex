import SwiftUI

@main
struct VodexApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    @SceneBuilder
    var body: some Scene {
        WindowGroup("VodexLifecycleKeepalive") {
            HiddenWindowView()
        }
        .defaultSize(width: 20, height: 20)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    NotificationCenter.default.post(name: .vodexOpenSettings, object: nil)
                }
            }
        }

        Settings {
            SettingsView(sessionController: self.appDelegate.sessionController)
        }
        .defaultSize(width: SettingsPane.general.preferredWidth, height: SettingsPane.general.preferredHeight)
        .windowResizability(.contentSize)
    }
}

private struct HiddenWindowView: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Color.clear
            .frame(width: 20, height: 20)
            .onReceive(NotificationCenter.default.publisher(for: .vodexOpenSettings)) { _ in
                Task { @MainActor in
                    self.openSettings()
                }
            }
            .onAppear {
                guard let window = NSApp.windows.first(where: { $0.title == "VodexLifecycleKeepalive" }) else {
                    return
                }
                window.styleMask = [.borderless]
                window.collectionBehavior = [.auxiliary, .ignoresCycle, .transient, .canJoinAllSpaces]
                window.isExcludedFromWindowsMenu = true
                window.level = .floating
                window.isOpaque = false
                window.alphaValue = 0
                window.backgroundColor = .clear
                window.hasShadow = false
                window.ignoresMouseEvents = true
                window.canHide = false
                window.setContentSize(NSSize(width: 1, height: 1))
                window.setFrameOrigin(NSPoint(x: -5000, y: -5000))
            }
    }
}

extension Notification.Name {
    static let vodexOpenSettings = Notification.Name("vodexOpenSettings")
}
