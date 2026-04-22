import Foundation
import XCTest

@testable import Vodex

@MainActor
final class SessionControllerTests: XCTestCase {
    func testBeginOnboardingTestModeClearsStaleVerificationState() {
        let controller = self.makeController()

        controller.lastTranscript = "stale transcript"
        controller.onboardingTestText = "stale transcript"
        controller.setupTestPassed = true

        controller.beginOnboardingTestMode()

        XCTAssertEqual(controller.onboardingTestText, "")
        XCTAssertFalse(controller.setupTestPassed)

        controller.evaluateOnboardingTestInput("stale transcript")
        XCTAssertFalse(controller.setupTestPassed)
    }

    func testOnboardingUsesFreshTranscriptFromCurrentRecording() async throws {
        let monitor = MockHoldShortcutMonitor(selectedKey: .defaultShortcut)
        let controller = self.makeController(holdShortcutMonitor: monitor)
        controller.permissions = PermissionSnapshot(microphone: .granted, listen: .granted, post: .granted)
        controller.authStatus = .healthy
        controller.backendCompatibilityState = .healthy

        controller.beginOnboardingTestMode()
        monitor.onPress?()
        try? await Task.sleep(for: .milliseconds(20))
        monitor.onRelease?()
        try? await Task.sleep(for: .milliseconds(20))

        controller.evaluateOnboardingTestInput("fresh transcript")

        XCTAssertEqual(controller.lastTranscript, "fresh transcript")
        XCTAssertTrue(controller.setupTestPassed)
    }

    func testStartupClearsLegacyBuiltInSelectionWhenSystemDefaultDiffers() {
        let audioCaptureService = MockAudioCaptureService()
        audioCaptureService.availableDevices = [
            AudioInputDevice(id: "AC-07-75-9B-08-2D:input", name: "Mithilesh's AirPods Pro"),
            AudioInputDevice(id: "BuiltInMicrophoneDevice", name: "MacBook Pro Microphone"),
        ]

        let controller = self.makeController(
            audioCaptureService: audioCaptureService,
            selectedMicrophoneID: "BuiltInMicrophoneDevice",
            defaultMicrophoneIDProvider: { "AC-07-75-9B-08-2D:input" }
        )

        controller.startup()

        XCTAssertNil(controller.selectedMicrophoneID)
    }

    private func makeController(
        holdShortcutMonitor: HoldShortcutMonitor? = nil,
        audioCaptureService: MockAudioCaptureService = MockAudioCaptureService(),
        selectedMicrophoneID: String? = nil,
        defaultMicrophoneIDProvider: @escaping @Sendable () -> String? = { nil }
    ) -> SessionController {
        let suiteName = "VodexTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)

        let preferences = PreferencesStore(defaults: defaults)
        preferences.selectedMicrophoneID = selectedMicrophoneID
        let permissionManager = PermissionManager(preferences: preferences)

        return SessionController(
            preferences: preferences,
            permissionManager: permissionManager,
            audioCaptureService: audioCaptureService,
            authProvider: MockAuthProvider(credentials: TestSupport.makeCredentials()),
            backendAdapter: MockBackendAdapter(),
            pasteInserter: MockPasteInserter(),
            holdShortcutMonitor: holdShortcutMonitor,
            defaultMicrophoneIDProvider: defaultMicrophoneIDProvider
        )
    }
}

private final class MockAudioCaptureService: AudioCaptureService, @unchecked Sendable {
    var availableDevices: [AudioInputDevice] = []
    var recentAudioLevel: Float = 0

    func refreshDevices() {}

    func startRecording(deviceID: String?) throws {
        _ = deviceID
    }

    func stopRecording() async throws -> RecordedAudioClip {
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        try Data("RIFFfakeWAVEfmt ".utf8).write(to: fileURL, options: .atomic)
        return RecordedAudioClip(fileURL: fileURL, duration: 1.0, frameCount: 16_000)
    }

    func cancelRecording() {}

    func cleanupStaleRecordings() {}
}

private struct MockBackendAdapter: CodexBackendAdapterProtocol {
    func preflight() async -> BackendPreflightResult {
        BackendPreflightResult(authStatus: .healthy, compatibilityState: .healthy, message: nil)
    }

    func transcribe(fileURL: URL) async throws -> TranscriptionResult {
        _ = fileURL
        return TranscriptionResult(text: "fresh transcript")
    }
}

@MainActor
private final class MockPasteInserter: PasteInserter {
    func paste(_ text: String) async -> PasteOutcome {
        _ = text
        return .pasted
    }

    func copyToPasteboard(_ text: String) {
        _ = text
    }
}

private final class MockHoldShortcutMonitor: HoldShortcutMonitor, @unchecked Sendable {
    var selectedKey: HoldKey
    var isKeyHeld = false
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    var onFailure: ((String) -> Void)?

    init(selectedKey: HoldKey) {
        self.selectedKey = selectedKey
    }

    func start() throws {}

    func stop() {
        self.isKeyHeld = false
    }
}
