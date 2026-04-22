import AVFoundation
import ApplicationServices
import AppKit
import Foundation

@MainActor
final class PermissionManager: ObservableObject {
    @Published private(set) var snapshot = PermissionSnapshot()

    private let preferences: PreferencesStore

    init(preferences: PreferencesStore = .shared) {
        self.preferences = preferences
        self.refreshStates()
    }

    func refreshStates() {
        self.snapshot = PermissionSnapshot(
            microphone: self.microphoneState(),
            listen: self.listenState(),
            post: self.postState()
        )
    }

    func requestPermission(_ kind: PermissionKind) async {
        switch kind {
        case .microphone:
            self.preferences.requestedMicrophonePermission = true
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        case .listen:
            self.preferences.requestedListenPermission = true
            _ = CGRequestListenEventAccess()
        case .post:
            self.preferences.requestedPostPermission = true
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }
        self.refreshStates()
    }

    func markRestartRequired(for kind: PermissionKind) {
        switch kind {
        case .listen:
            self.snapshot.listen = .restartRequired
        case .post:
            self.snapshot.post = .restartRequired
        case .microphone:
            self.snapshot.microphone = .restartRequired
        }
    }

    func openSystemSettings(for kind: PermissionKind) {
        let rawURL: String = switch kind {
        case .microphone:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .listen:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
        case .post:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        }
        guard let url = URL(string: rawURL) else { return }
        NSWorkspace.shared.open(url)
    }

    private func microphoneState() -> PermissionState {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            .granted
        case .notDetermined:
            self.preferences.requestedMicrophonePermission ? .unknown : .requestable
        case .denied, .restricted:
            .denied
        @unknown default:
            .unknown
        }
    }

    private func listenState() -> PermissionState {
        if CGPreflightListenEventAccess() {
            return .granted
        }
        return self.preferences.requestedListenPermission ? .denied : .requestable
    }

    private func postState() -> PermissionState {
        if AXIsProcessTrusted() {
            return .granted
        }
        return self.preferences.requestedPostPermission ? .denied : .requestable
    }
}
