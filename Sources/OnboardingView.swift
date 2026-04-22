import AppKit
import SwiftUI

struct OnboardingView: View {
    @ObservedObject var sessionController: SessionController
    let onFinished: () -> Void

    @State private var stepIndex = 0

    private let steps = OnboardingStep.allCases

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: true) {
                self.currentStepView
                    .frame(maxWidth: 560, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.horizontal, 40)
                    .padding(.top, 34)
                    .padding(.bottom, 28)
            }
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            VStack(spacing: 16) {
                self.progressIndicator

                HStack(spacing: 12) {
                    Button("Back") {
                        self.stepIndex = max(0, self.stepIndex - 1)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(self.stepIndex == 0)

                    Spacer()

                    if self.currentStep == .testDictation {
                        Button("Finish Setup") {
                            self.sessionController.finishOnboarding()
                            if self.sessionController.onboardingComplete {
                                self.onFinished()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(!self.canAdvance)
                    } else {
                        Button("Continue") {
                            self.stepIndex += 1
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(!self.canAdvance)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            .background(Color(nsColor: .underPageBackgroundColor))
        }
        .frame(minWidth: 680, minHeight: 760)
        .onAppear {
            self.updateTestMode(for: self.currentStep)
        }
        .onChange(of: self.stepIndex) { _, _ in
            self.updateTestMode(for: self.currentStep)
        }
    }

    private var currentStep: OnboardingStep {
        self.steps[self.stepIndex]
    }

    @ViewBuilder
    private var currentStepView: some View {
        switch self.currentStep {
        case .disclaimer:
            self.disclaimerStep
        case .auth:
            self.authStep
        case .permissions:
            self.permissionsStep
        case .shortcut:
            self.shortcutStep
        case .testDictation:
            self.testDictationStep
        }
    }

    private var progressIndicator: some View {
        HStack(spacing: 8) {
            ForEach(Array(self.steps.enumerated()), id: \.offset) { index, step in
                VStack(spacing: 8) {
                    Capsule()
                        .fill(index <= self.stepIndex ? Color.primary : Color.primary.opacity(0.12))
                        .frame(width: index == self.stepIndex ? 34 : 18, height: 6)

                    Text(step.shortLabel)
                        .font(.system(size: 11, weight: index == self.stepIndex ? .semibold : .medium))
                        .foregroundStyle(index == self.stepIndex ? .primary : .secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var canAdvance: Bool {
        switch self.currentStep {
        case .disclaimer:
            true
        case .auth:
            self.sessionController.authStatus == .healthy
                && self.sessionController.backendCompatibilityState != .incompatible
        case .permissions:
            self.sessionController.permissions.allGranted
        case .shortcut:
            true
        case .testDictation:
            self.sessionController.setupTestPassed
        }
    }

    private func updateTestMode(for step: OnboardingStep) {
        if step == .testDictation {
            self.sessionController.beginOnboardingTestMode()
        } else {
            self.sessionController.endOnboardingTestMode()
        }
    }

    private var disclaimerStep: some View {
        OnboardingStepLayout(
            eyebrow: "Step \(self.stepIndex + 1) of \(self.steps.count)",
            title: self.currentStep.title,
            subtitle: self.currentStep.subtitle
        ) {
            VStack(alignment: .leading, spacing: 16) {
                OnboardingPanel {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Vodex uses your existing Codex subscription for dictation on this Mac.")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)

                        Text("`codex` must be installed and signed in before setup can continue.")
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                OnboardingCallout(
                    tone: .info,
                    icon: "mic.fill",
                    title: "What Vodex does",
                    message: "Hold your shortcut, speak, release, and Vodex pastes the returned transcript into the focused field."
                )
            }
        }
    }

    private var authStep: some View {
        OnboardingStepLayout(
            eyebrow: "Step \(self.stepIndex + 1) of \(self.steps.count)",
            title: self.currentStep.title,
            subtitle: self.currentStep.subtitle
        ) {
            VStack(alignment: .leading, spacing: 16) {
                OnboardingPanel {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Text("Expected auth file")
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("~/.codex/auth.json")
                                .font(.system(.body, design: .monospaced))
                        }

                        OnboardingStatusRow(
                            title: "Auth status",
                            value: self.sessionController.authStatus.title,
                            tone: tone(for: self.sessionController.authStatus)
                        )

                        OnboardingStatusRow(
                            title: "Backend status",
                            value: self.sessionController.backendCompatibilityState.title,
                            tone: tone(for: self.sessionController.backendCompatibilityState)
                        )

                        if let message = self.sessionController.backendMessage,
                           !message.isEmpty
                        {
                            OnboardingCallout(
                                tone: tone(for: self.sessionController.backendCompatibilityState),
                                icon: "info.circle.fill",
                                title: "Current result",
                                message: message
                            )
                        }
                    }
                }

                if self.sessionController.authStatus != .healthy {
                    OnboardingPanel {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("If Vodex cannot find your login, run this in Terminal:")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.primary)

                            Text("codex login")
                                .font(.system(.body, design: .monospaced))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    Color(nsColor: .windowBackgroundColor),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                        }
                    }
                }

                Button("Recheck Login") {
                    Task { await self.sessionController.recheckBackend() }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
    }

    private var permissionsStep: some View {
        OnboardingStepLayout(
            eyebrow: "Step \(self.stepIndex + 1) of \(self.steps.count)",
            title: self.currentStep.title,
            subtitle: self.currentStep.subtitle
        ) {
            VStack(alignment: .leading, spacing: 14) {
                OnboardingPermissionRow(
                    title: "Microphone",
                    subtitle: "Needed to capture dictation audio while the shortcut is held.",
                    state: self.sessionController.permissions.microphone
                ) {
                    self.sessionController.requestPermission(.microphone)
                } openSettings: {
                    self.sessionController.openSystemSettings(for: .microphone)
                }

                OnboardingPermissionRow(
                    title: "Input Monitoring",
                    subtitle: "Needed to detect global shortcuts such as Fn, Right Option, and custom key combos.",
                    state: self.sessionController.permissions.listen
                ) {
                    self.sessionController.requestPermission(.listen)
                } openSettings: {
                    self.sessionController.openSystemSettings(for: .listen)
                }

                OnboardingPermissionRow(
                    title: "Accessibility",
                    subtitle: "Needed to post one synthetic paste into the currently focused text field.",
                    state: self.sessionController.permissions.post
                ) {
                    self.sessionController.requestPermission(.post)
                } openSettings: {
                    self.sessionController.openSystemSettings(for: .post)
                }
            }
        }
    }

    private var shortcutStep: some View {
        OnboardingStepLayout(
            eyebrow: "Step \(self.stepIndex + 1) of \(self.steps.count)",
            title: self.currentStep.title,
            subtitle: self.currentStep.subtitle
        ) {
            VStack(alignment: .leading, spacing: 16) {
                ShortcutRecorderView(shortcut: self.sessionController.holdKey) { shortcut in
                    self.sessionController.setHoldKey(shortcut)
                }

                Text("You can keep the default shortcut for now and change it again later in Settings.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var testDictationStep: some View {
        OnboardingStepLayout(
            eyebrow: "Step \(self.stepIndex + 1) of \(self.steps.count)",
            title: self.currentStep.title,
            subtitle: self.currentStep.subtitle
        ) {
            VStack(alignment: .leading, spacing: 16) {
                OnboardingCallout(
                    tone: self.sessionController.setupTestPassed ? .success : .info,
                    icon: self.sessionController.setupTestPassed ? "checkmark.circle.fill" : "mic.fill",
                    title: self.sessionController.setupTestPassed ? "That worked" : "Try it out",
                    message: self.sessionController.setupTestPassed
                        ? "Nice. Your words came through. You can try another phrase if you want, or finish setup."
                        : "Click in the field below, hold \(self.sessionController.holdKey.displayName), say a short phrase, and release. You should see your words come alive here."
                )

                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor))

                    if self.sessionController.onboardingTestText.isEmpty {
                        Text("Click here, hold your shortcut, speak, and watch your words appear here.")
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                    }

                    TextEditor(text: Binding(
                        get: { self.sessionController.onboardingTestText },
                        set: { self.sessionController.evaluateOnboardingTestInput($0) }
                    ))
                    .font(.system(size: 14))
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(Color.clear)
                }
                .frame(minHeight: 220)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                )

                HStack(spacing: 10) {
                    Button("Open TextEdit") {
                        self.sessionController.openTextEdit()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)

                    if self.sessionController.setupTestPassed {
                        OnboardingStatusBadge(label: "Looks good", tone: .success)
                    }
                }
            }
        }
    }
}

private enum OnboardingStep: CaseIterable {
    case disclaimer
    case auth
    case permissions
    case shortcut
    case testDictation

    var shortLabel: String {
        switch self {
        case .disclaimer:
            "Intro"
        case .auth:
            "Account"
        case .permissions:
            "Privacy"
        case .shortcut:
            "Shortcut"
        case .testDictation:
            "Test"
        }
    }

    var title: String {
        switch self {
        case .disclaimer:
            "Use your Codex subscription"
        case .auth:
            "Check your Codex login"
        case .permissions:
            "Grant the required permissions"
        case .shortcut:
            "Choose your shortcut"
        case .testDictation:
            "Try it out"
        }
    }

    var subtitle: String {
        switch self {
        case .disclaimer:
            "Vodex reads your local Codex login and uses it for dictation on this Mac."
        case .auth:
            "Vodex requires a valid local `codex` login before setup can continue."
        case .permissions:
            "Vodex needs microphone access, Input Monitoring for global shortcuts, and Accessibility for paste."
        case .shortcut:
            "Pick the shortcut you want to hold when dictating."
        case .testDictation:
            "Give Vodex a quick try and see your words appear below."
        }
    }
}

enum OnboardingTone {
    case neutral
    case info
    case success
    case warning
    case error

    var foregroundColor: Color {
        switch self {
        case .neutral:
            Color.primary
        case .info:
            Color.accentColor
        case .success:
            Color.green
        case .warning:
            Color.orange
        case .error:
            Color.red
        }
    }

    var backgroundColor: Color {
        switch self {
        case .neutral:
            Color.primary.opacity(0.06)
        case .info:
            Color.accentColor.opacity(0.12)
        case .success:
            Color.green.opacity(0.12)
        case .warning:
            Color.orange.opacity(0.14)
        case .error:
            Color.red.opacity(0.12)
        }
    }
}

private struct OnboardingStepLayout<Content: View>: View {
    let eyebrow: String
    let title: String
    let subtitle: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 8) {
                Text(self.eyebrow)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)

                Text(self.title)
                    .font(.system(size: 31, weight: .bold))
                    .foregroundStyle(.primary)

                Text(self.subtitle)
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            self.content
        }
    }
}

private struct OnboardingPanel<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            self.content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

struct OnboardingStatusBadge: View {
    let label: String
    let tone: OnboardingTone

    var body: some View {
        Text(self.label)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(self.tone.foregroundColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(self.tone.backgroundColor, in: Capsule())
    }
}

private struct OnboardingStatusRow: View {
    let title: String
    let value: String
    let tone: OnboardingTone

    var body: some View {
        HStack {
            Text(self.title)
                .foregroundStyle(.secondary)
            Spacer()
            OnboardingStatusBadge(label: self.value, tone: self.tone)
        }
    }
}

private struct OnboardingListRow: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: self.icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(self.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)

                Text(self.message)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

struct OnboardingCallout: View {
    let tone: OnboardingTone
    let icon: String
    let title: String
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: self.icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(self.tone.foregroundColor)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                Text(self.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)

                Text(self.message)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(self.tone.backgroundColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct OnboardingPermissionRow: View {
    let title: String
    let subtitle: String
    let state: PermissionState
    let request: () -> Void
    let openSettings: () -> Void

    var body: some View {
        OnboardingPanel {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(self.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)

                        Text(self.subtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer()

                    OnboardingStatusBadge(label: self.state.title, tone: tone(for: self.state))
                }

                if self.state != .granted {
                    HStack(spacing: 10) {
                        if self.state == .unknown || self.state == .requestable {
                            Button("Request") {
                                self.request()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                        }

                        if self.state == .denied || self.state == .restartRequired {
                            Button("Open System Settings") {
                                self.openSettings()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                        }
                    }
                }
            }
        }
    }
}

struct ShortcutKeyRow: View {
    let tokens: [String]

    init(shortcut: HoldKey) {
        self.tokens = shortcut.displayTokens
    }

    init(tokens: [String]) {
        self.tokens = tokens
    }

    var body: some View {
        HStack(spacing: 8) {
            ForEach(self.tokens, id: \.self) { token in
                ShortcutTokenView(label: token)
            }
        }
    }
}

struct ShortcutTokenView: View {
    let label: String

    var body: some View {
        Text(self.label)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }
}

private func tone(for permissionState: PermissionState) -> OnboardingTone {
    switch permissionState {
    case .granted:
        .success
    case .requestable, .unknown:
        .warning
    case .denied, .restartRequired:
        .error
    }
}

private func tone(for authStatus: AuthStatus) -> OnboardingTone {
    switch authStatus {
    case .healthy:
        .success
    case .backendUnavailable:
        .warning
    case .missingAuth, .needsRelogin, .noCodexEntitlement, .quotaExhausted:
        .error
    }
}

private func tone(for compatibilityState: BackendCompatibilityState) -> OnboardingTone {
    switch compatibilityState {
    case .healthy:
        .success
    case .serviceUnavailable:
        .warning
    case .incompatible:
        .error
    }
}
