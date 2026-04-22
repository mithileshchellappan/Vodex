import AppKit
import AVFoundation
import Combine
import Foundation

@MainActor
final class SessionController: NSObject, ObservableObject {
    @Published var sessionState: SessionState = .idle {
        didSet { self.hudController.update(for: self.sessionState) }
    }
    @Published var authStatus: AuthStatus = .missingAuth
    @Published var backendCompatibilityState: BackendCompatibilityState = .healthy
    @Published var backendMessage: String?
    @Published var permissions = PermissionSnapshot()
    @Published var holdKey: HoldKey
    @Published var onboardingComplete: Bool
    @Published var availableMicrophones: [AudioInputDevice] = []
    @Published var selectedMicrophoneID: String?
    @Published var lastTranscript: String = ""
    @Published var launchAtLoginState: LaunchAtLoginState = .disabled
    @Published var onboardingTestText: String = ""
    @Published var setupTestPassed = false

    var openSettingsHandler: (() -> Void)?
    var openOnboardingHandler: (() -> Void)?

    private let preferences: PreferencesStore
    private let permissionManager: PermissionManager
    private let audioCaptureService: AudioCaptureService
    private let authProvider: CodexAuthProviderProtocol
    private let backendAdapter: CodexBackendAdapterProtocol
    private let pasteInserter: PasteInserter
    private let launchAtLoginManager: LaunchAtLoginManager
    private let diagnosticsExporter: DiagnosticsExporter
    private let defaultMicrophoneIDProvider: @Sendable () -> String?
    private let hudController = HUDPanelController()
    private let holdShortcutMonitor: HoldShortcutMonitor
    private let logger = AppLogger.shared

    private var allowsOnboardingTestRecording = false
    private var onboardingVerificationTranscript: String?
    private var resetWorkItem: DispatchWorkItem?
    private var audioLevelTimer: Timer?

    init(
        preferences: PreferencesStore = .shared,
        permissionManager: PermissionManager? = nil,
        audioCaptureService: AudioCaptureService? = nil,
        authProvider: CodexAuthProviderProtocol? = nil,
        backendAdapter: CodexBackendAdapterProtocol? = nil,
        pasteInserter: PasteInserter? = nil,
        launchAtLoginManager: LaunchAtLoginManager? = nil,
        diagnosticsExporter: DiagnosticsExporter? = nil,
        holdShortcutMonitor: HoldShortcutMonitor? = nil,
        defaultMicrophoneIDProvider: @escaping @Sendable () -> String? = {
            AVCaptureDevice.default(for: .audio)?.uniqueID
        }
    ) {
        self.preferences = preferences
        self.permissionManager = permissionManager ?? PermissionManager(preferences: preferences)
        self.audioCaptureService = audioCaptureService ?? AVCaptureAudioRecorder()
        let authProvider = authProvider ?? LocalCodexAuthProvider()
        self.authProvider = authProvider
        self.backendAdapter = backendAdapter ?? PrivateCodexBackendAdapter(authProvider: authProvider)
        self.pasteInserter = pasteInserter ?? DefaultPasteInserter()
        self.launchAtLoginManager = launchAtLoginManager ?? LaunchAtLoginManager()
        self.diagnosticsExporter = diagnosticsExporter ?? DiagnosticsExporter()
        self.defaultMicrophoneIDProvider = defaultMicrophoneIDProvider
        self.holdKey = preferences.holdKey
        self.onboardingComplete = preferences.onboardingComplete
        self.selectedMicrophoneID = preferences.selectedMicrophoneID
        self.holdShortcutMonitor = holdShortcutMonitor ?? EventTapHoldShortcutMonitor(selectedKey: preferences.holdKey)
        super.init()

        self.holdShortcutMonitor.onPress = { [weak self] in
            Task { @MainActor in
                self?.handleHoldKeyPress()
            }
        }
        self.holdShortcutMonitor.onRelease = { [weak self] in
            Task { @MainActor in
                self?.handleHoldKeyRelease()
            }
        }
        self.holdShortcutMonitor.onFailure = { [weak self] message in
            Task { @MainActor in
                self?.showTransientState(.error(message), resetAfter: 3.0)
            }
        }
    }

    var menuStatusText: String {
        if !self.onboardingComplete {
            return "Setup required"
        }
        switch self.backendCompatibilityState {
        case .incompatible:
            return "Backend incompatible"
        case .serviceUnavailable:
            return "Backend unavailable"
        case .healthy:
            return self.sessionState.statusText
        }
    }

    func startup() {
        self.logger.log(.info, category: "App", "Vodex startup")
        self.audioCaptureService.cleanupStaleRecordings()
        self.audioCaptureService.refreshDevices()
        self.availableMicrophones = self.audioCaptureService.availableDevices
        self.normalizeSelectedMicrophoneIfNeeded()
        self.refreshPermissions()
        self.refreshLaunchAtLoginState()

        Task {
            await self.recheckBackend()
        }
    }

    func prepareForTermination() {
        self.stopAudioLevelUpdates()
        self.holdShortcutMonitor.stop()
        self.audioCaptureService.cancelRecording()
    }

    func openSettings() {
        self.openSettingsHandler?()
    }

    func openOnboarding() {
        self.openOnboardingHandler?()
    }

    func refreshPermissions() {
        self.permissionManager.refreshStates()
        self.permissions = self.permissionManager.snapshot
        self.startMonitoringIfPossible()
    }

    func requestPermission(_ kind: PermissionKind) {
        Task {
            await self.permissionManager.requestPermission(kind)
            self.permissions = self.permissionManager.snapshot
            self.startMonitoringIfPossible()
        }
    }

    func openSystemSettings(for kind: PermissionKind) {
        self.permissionManager.openSystemSettings(for: kind)
    }

    func recheckBackend() async {
        let result = await self.backendAdapter.preflight()
        self.authStatus = result.authStatus
        self.backendCompatibilityState = result.compatibilityState
        self.backendMessage = result.message
        self.startMonitoringIfPossible()
    }

    func setHoldKey(_ holdKey: HoldKey) {
        if let validationError = holdKey.validationError {
            self.showTransientState(.error(validationError.localizedDescription), resetAfter: 3.0)
            return
        }
        self.holdKey = holdKey
        self.preferences.holdKey = holdKey
        self.holdShortcutMonitor.selectedKey = holdKey
        self.startMonitoringIfPossible()
    }

    func setSelectedMicrophoneID(_ microphoneID: String?) {
        self.selectedMicrophoneID = microphoneID
        self.preferences.selectedMicrophoneID = microphoneID
    }

    func refreshAvailableMicrophones() {
        self.audioCaptureService.refreshDevices()
        self.availableMicrophones = self.audioCaptureService.availableDevices
    }

    func setLaunchAtLoginEnabled(_ enabled: Bool) {
        do {
            try self.launchAtLoginManager.setEnabled(enabled)
        } catch {
            self.showTransientState(.error(error.localizedDescription), resetAfter: 3.0)
        }
        self.refreshLaunchAtLoginState()
    }

    func openLoginItemsSettings() {
        self.launchAtLoginManager.openLoginItemsSettings()
    }

    func copyLastTranscript() {
        guard !self.lastTranscript.isEmpty else { return }
        self.pasteInserter.copyToPasteboard(self.lastTranscript)
    }

    func exportDiagnostics() {
        self.diagnosticsExporter.export(summary: self.diagnosticsSummary())
    }

    func rerunSetup() {
        self.onboardingComplete = false
        self.preferences.onboardingComplete = false
        self.setupTestPassed = false
        self.openOnboarding()
    }

    func beginOnboardingTestMode() {
        self.allowsOnboardingTestRecording = true
        self.onboardingVerificationTranscript = nil
        self.onboardingTestText = ""
        self.setupTestPassed = false
        self.startMonitoringIfPossible()
    }

    func endOnboardingTestMode() {
        self.allowsOnboardingTestRecording = false
        self.onboardingVerificationTranscript = nil
        if !self.onboardingComplete {
            self.holdShortcutMonitor.stop()
        }
    }

    func evaluateOnboardingTestInput(_ text: String) {
        self.onboardingTestText = text
        if let onboardingVerificationTranscript = self.onboardingVerificationTranscript,
           !onboardingVerificationTranscript.isEmpty,
           text.contains(onboardingVerificationTranscript)
        {
            self.setupTestPassed = true
        }
    }

    func finishOnboarding() {
        guard self.setupTestPassed,
              self.permissions.allGranted,
              self.authStatus == .healthy,
              self.backendCompatibilityState != .incompatible
        else {
            return
        }
        self.onboardingComplete = true
        self.preferences.onboardingComplete = true
        self.allowsOnboardingTestRecording = false
        self.startMonitoringIfPossible()
    }

    func openTextEdit() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") else {
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private func refreshLaunchAtLoginState() {
        self.launchAtLoginState = self.launchAtLoginManager.currentState()
    }

    private func startMonitoringIfPossible() {
        self.holdShortcutMonitor.selectedKey = self.holdKey
        guard (self.onboardingComplete || self.allowsOnboardingTestRecording),
              self.backendCompatibilityState != .incompatible,
              self.permissions.listen == .granted
        else {
            self.holdShortcutMonitor.stop()
            return
        }

        do {
            try self.holdShortcutMonitor.start()
        } catch {
            self.showTransientState(.error(error.localizedDescription), resetAfter: 3.0)
        }
    }

    private func handleHoldKeyPress() {
        guard self.sessionState == .idle else { return }
        guard self.permissions.microphone == .granted else {
            self.showTransientState(.error("Microphone permission is required."), resetAfter: 3.0)
            return
        }
        guard self.backendCompatibilityState != .incompatible else {
            self.showTransientState(.error("Vodex is temporarily incompatible with the current Codex backend."), resetAfter: 3.0)
            return
        }

        switch self.authStatus {
        case .missingAuth:
            self.showTransientState(.error("Codex login is missing. Run `codex` and sign in."), resetAfter: 3.0)
            return
        case .needsRelogin:
            self.showTransientState(.error("Codex login expired. Run `codex` and sign in again."), resetAfter: 3.0)
            return
        case .noCodexEntitlement:
            self.showTransientState(.error("This account does not expose Codex usage data."), resetAfter: 3.0)
            return
        case .quotaExhausted:
            self.showTransientState(.error("Your Codex quota is exhausted."), resetAfter: 3.0)
            return
        case .backendUnavailable, .healthy:
            break
        }

        do {
            try self.audioCaptureService.startRecording(deviceID: self.selectedMicrophoneID)
            self.startAudioLevelUpdates()
            self.sessionState = .recording
        } catch {
            self.showTransientState(.error(error.localizedDescription), resetAfter: 3.0)
        }
    }

    private func handleHoldKeyRelease() {
        guard self.sessionState == .recording else { return }
        self.stopAudioLevelUpdates()
        self.sessionState = .transcribing

        Task {
            do {
                let clip = try await self.audioCaptureService.stopRecording()
                defer { try? FileManager.default.removeItem(at: clip.fileURL) }

                let result = try await self.backendAdapter.transcribe(fileURL: clip.fileURL)
                let trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    self.showTransientState(.nothingTranscribed, resetAfter: 1.5)
                    return
                }

                self.lastTranscript = trimmed
                if self.allowsOnboardingTestRecording {
                    self.onboardingVerificationTranscript = trimmed
                }
                self.logger.log(.info, category: "Transcription", "Received transcript with \(trimmed.count) characters")

                if self.permissions.post == .granted {
                    let pasteOutcome = await self.pasteInserter.paste(trimmed)
                    switch pasteOutcome {
                    case .pasted:
                        self.showTransientState(.success, resetAfter: 1.0)
                    case .unavailable:
                        self.showTransientState(.error("Vodex could not insert into the focused field. Use Copy Last Transcript."), resetAfter: 3.0)
                    }
                } else {
                    self.showTransientState(.error("Accessibility permission is required to insert into other apps. Use Copy Last Transcript."), resetAfter: 3.0)
                }
            } catch let error as CodexBackendError {
                self.logger.log(.error, category: "Session", "Transcription failed: \(String(describing: error))")
                switch error {
                case .incompatible:
                    self.backendCompatibilityState = .incompatible
                case .backendUnavailable:
                    self.backendCompatibilityState = .serviceUnavailable
                default:
                    break
                }
                self.showTransientState(.error(error.localizedDescription), resetAfter: 3.0)
            } catch {
                self.logger.log(.error, category: "Session", "Session failed: \(String(describing: error))")
                self.showTransientState(.error(error.localizedDescription), resetAfter: 3.0)
            }
        }
    }

    private func showTransientState(_ state: SessionState, resetAfter delay: TimeInterval) {
        self.resetWorkItem?.cancel()
        if state != .recording {
            self.stopAudioLevelUpdates()
        }
        self.sessionState = state
        let workItem = DispatchWorkItem { [weak self] in
            self?.sessionState = .idle
        }
        self.resetWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func normalizeSelectedMicrophoneIfNeeded() {
        let defaultMicrophoneID = self.defaultMicrophoneIDProvider()
        let availableIDs = Set(self.availableMicrophones.map(\.id))

        self.logger.log(
            .info,
            category: "Audio",
            "Microphone selection startup selected=\(self.selectedMicrophoneID ?? "default") systemDefault=\(defaultMicrophoneID ?? "none")"
        )

        guard let selectedMicrophoneID = self.selectedMicrophoneID else {
            return
        }

        if !availableIDs.contains(selectedMicrophoneID) {
            self.logger.log(
                .info,
                category: "Audio",
                "Clearing unavailable microphone selection \(selectedMicrophoneID) and falling back to system default."
            )
            self.setSelectedMicrophoneID(nil)
            return
        }

        if selectedMicrophoneID == "BuiltInMicrophoneDevice",
           let defaultMicrophoneID,
           defaultMicrophoneID != selectedMicrophoneID
        {
            self.logger.log(
                .info,
                category: "Audio",
                "Clearing legacy built-in microphone selection in favor of system default \(defaultMicrophoneID)."
            )
            self.setSelectedMicrophoneID(nil)
        }
    }

    private func startAudioLevelUpdates() {
        self.stopAudioLevelUpdates()
        self.hudController.setRecordingLevel(self.audioCaptureService.recentAudioLevel)

        let timer = Timer(
            timeInterval: 1.0 / 30.0,
            target: self,
            selector: #selector(self.handleAudioLevelTimerTick),
            userInfo: nil,
            repeats: true
        )
        self.audioLevelTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopAudioLevelUpdates() {
        self.audioLevelTimer?.invalidate()
        self.audioLevelTimer = nil
        self.hudController.setRecordingLevel(0)
    }

    @objc
    private func handleAudioLevelTimerTick() {
        guard self.sessionState == .recording else { return }
        self.hudController.setRecordingLevel(self.audioCaptureService.recentAudioLevel)
    }

    private func diagnosticsSummary() -> String {
        """
        onboardingComplete: \(self.onboardingComplete)
        authStatus: \(self.authStatus.rawValue)
        backendCompatibilityState: \(self.backendCompatibilityState.rawValue)
        sessionState: \(self.sessionState.statusText)
        permissions:
          microphone: \(self.permissions.microphone.rawValue)
          listen: \(self.permissions.listen.rawValue)
          post: \(self.permissions.post.rawValue)
        holdKey: \(self.holdKey.displayName) [keyCode=\(self.holdKey.keyCode), kind=\(self.holdKey.kind.rawValue), modifiers=\(self.holdKey.modifiers.rawValue)]
        selectedMicrophoneID: \(self.selectedMicrophoneID ?? "default")
        launchAtLoginState: \(self.launchAtLoginState.rawValue)
        lastTranscriptLength: \(self.lastTranscript.count)
        """
    }
}
