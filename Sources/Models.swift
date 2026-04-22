import AVFoundation
import AppKit
import Foundation

enum PermissionKind: String, CaseIterable, Identifiable {
    case microphone
    case listen
    case post

    var id: String { self.rawValue }

    var title: String {
        switch self {
        case .microphone:
            "Microphone"
        case .listen:
            "Input Monitoring"
        case .post:
            "Accessibility"
        }
    }
}

enum PermissionState: String, Codable {
    case unknown
    case requestable
    case denied
    case granted
    case restartRequired

    var title: String {
        switch self {
        case .unknown:
            "Unknown"
        case .requestable:
            "Needs Request"
        case .denied:
            "Denied"
        case .granted:
            "Granted"
        case .restartRequired:
            "Restart Required"
        }
    }
}

enum AuthStatus: String, Codable {
    case missingAuth
    case needsRelogin
    case noCodexEntitlement
    case quotaExhausted
    case backendUnavailable
    case healthy

    var title: String {
        switch self {
        case .missingAuth:
            "Missing Auth"
        case .needsRelogin:
            "Needs Re-login"
        case .noCodexEntitlement:
            "No Codex Entitlement"
        case .quotaExhausted:
            "Quota Exhausted"
        case .backendUnavailable:
            "Backend Unavailable"
        case .healthy:
            "Healthy"
        }
    }
}

enum BackendCompatibilityState: String, Codable {
    case healthy
    case serviceUnavailable
    case incompatible

    var title: String {
        switch self {
        case .healthy:
            "Healthy"
        case .serviceUnavailable:
            "Service Unavailable"
        case .incompatible:
            "Incompatible"
        }
    }
}

enum SessionState: Equatable {
    case idle
    case recording
    case transcribing
    case success
    case nothingTranscribed
    case error(String)

    var statusText: String {
        switch self {
        case .idle:
            "Ready"
        case .recording:
            "Recording"
        case .transcribing:
            "Transcribing"
        case .success:
            "Inserted"
        case .nothingTranscribed:
            "Nothing transcribed"
        case let .error(message):
            message
        }
    }
}

enum SessionError: LocalizedError, Equatable {
    case message(String)

    var errorDescription: String? {
        switch self {
        case let .message(message):
            message
        }
    }
}

enum LaunchAtLoginState: String {
    case enabled
    case disabled
    case requiresApproval
    case unavailable
}

struct PermissionSnapshot: Equatable {
    var microphone: PermissionState = .unknown
    var listen: PermissionState = .unknown
    var post: PermissionState = .unknown

    var allGranted: Bool {
        self.microphone == .granted
            && self.listen == .granted
            && self.post == .granted
    }
}

struct AudioInputDevice: Identifiable, Equatable {
    let id: String
    let name: String
}

struct RecordedAudioClip: Equatable {
    let fileURL: URL
    let duration: TimeInterval
    let frameCount: AVAudioFramePosition
}

struct CodexCredentials: Equatable {
    let accessToken: String
    let refreshToken: String
    let idToken: String?
    let accountID: String
    let expiresAt: Date?
}

struct BackendPreflightResult: Equatable {
    let authStatus: AuthStatus
    let compatibilityState: BackendCompatibilityState
    let message: String?
}

struct TranscriptionResult: Equatable {
    let text: String
}

enum PasteOutcome: Equatable {
    case pasted
    case unavailable
}

enum BackendCompatibilitySignal: Equatable {
    case none
    case serviceUnavailable(String)
    case incompatible(String)
}

enum CodexAuthProviderError: LocalizedError, Equatable {
    case missingAuth(String)
    case needsRelogin(String)
    case invalidAuth(String)

    var errorDescription: String? {
        switch self {
        case let .missingAuth(message),
             let .needsRelogin(message),
             let .invalidAuth(message):
            message
        }
    }
}

enum CodexBackendError: LocalizedError, Equatable {
    case needsRelogin(String)
    case backendUnavailable(String)
    case incompatible(String)
    case uploadFailed(String)
    case invalidResponse(String)

    var errorDescription: String? {
        switch self {
        case let .needsRelogin(message),
             let .backendUnavailable(message),
             let .incompatible(message),
             let .uploadFailed(message),
             let .invalidResponse(message):
            message
        }
    }
}

protocol CodexAuthProviderProtocol: Sendable {
    func loadStoredCredentials() throws -> CodexCredentials
    func validCredentials(forceRefresh: Bool) async throws -> CodexCredentials
}

protocol CodexBackendAdapterProtocol: Sendable {
    func preflight() async -> BackendPreflightResult
    func transcribe(fileURL: URL) async throws -> TranscriptionResult
}

protocol AudioCaptureService: AnyObject, Sendable {
    var availableDevices: [AudioInputDevice] { get }
    var recentAudioLevel: Float { get }
    func refreshDevices()
    func startRecording(deviceID: String?) throws
    func stopRecording() async throws -> RecordedAudioClip
    func cancelRecording()
    func cleanupStaleRecordings()
}

protocol PasteInserter {
    @MainActor
    func paste(_ text: String) async -> PasteOutcome

    @MainActor
    func copyToPasteboard(_ text: String)
}

protocol HoldShortcutMonitor: AnyObject {
    var selectedKey: HoldKey { get set }
    var isKeyHeld: Bool { get }
    var onPress: (() -> Void)? { get set }
    var onRelease: (() -> Void)? { get set }
    var onFailure: ((String) -> Void)? { get set }
    func start() throws
    func stop()
}
