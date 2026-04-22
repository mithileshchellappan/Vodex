import AppKit
import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable, Hashable {
    case general
    case dictation
    case permissions
    case advanced

    var id: String { self.rawValue }

    var title: String {
        switch self {
        case .general:
            "General"
        case .dictation:
            "Dictation"
        case .permissions:
            "Permissions"
        case .advanced:
            "Advanced"
        }
    }

    var icon: String {
        switch self {
        case .general:
            "gearshape"
        case .dictation:
            "waveform.badge.mic"
        case .permissions:
            "lock.shield"
        case .advanced:
            "slider.horizontal.3"
        }
    }

    var preferredWidth: CGFloat {
        switch self {
        case .general, .advanced:
            520
        case .dictation:
            600
        case .permissions:
            620
        }
    }

    var preferredHeight: CGFloat {
        560
    }
}

struct SettingsView: View {
    @ObservedObject var sessionController: SessionController

    @State private var selectedPane: SettingsPane = .general
    @State private var contentWidth: CGFloat = SettingsPane.general.preferredWidth
    @State private var contentHeight: CGFloat = SettingsPane.general.preferredHeight

    var body: some View {
        TabView(selection: self.$selectedPane) {
            GeneralSettingsPane(sessionController: self.sessionController)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsPane.general)

            DictationSettingsPane(sessionController: self.sessionController)
                .tabItem { Label("Dictation", systemImage: "waveform.badge.mic") }
                .tag(SettingsPane.dictation)

            PermissionsSettingsPane(sessionController: self.sessionController)
                .tabItem { Label("Permissions", systemImage: "lock.shield") }
                .tag(SettingsPane.permissions)

            AdvancedSettingsPane(sessionController: self.sessionController)
                .tabItem { Label("Advanced", systemImage: "slider.horizontal.3") }
                .tag(SettingsPane.advanced)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .frame(width: self.contentWidth, height: self.contentHeight)
        .onAppear {
            self.updateLayout(for: self.selectedPane, animate: false)
        }
        .onChange(of: self.selectedPane) { _, newValue in
            self.updateLayout(for: newValue, animate: true)
        }
    }

    private func updateLayout(for pane: SettingsPane, animate: Bool) {
        let change = {
            self.contentWidth = pane.preferredWidth
            self.contentHeight = pane.preferredHeight
        }
        if animate {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                change()
            }
        } else {
            change()
        }
        Self.resizeSettingsWindow(width: pane.preferredWidth, height: pane.preferredHeight, animate: animate)
    }

    private static let settingsWindowIdentifier = "com_apple_SwiftUI_Settings_window"
    private static let knownTabTitles = Set(SettingsPane.allCases.map(\.title))

    private static func resizeSettingsWindow(width: CGFloat, height: CGFloat, animate: Bool) {
        guard let window = NSApp.windows.first(where: {
            $0.identifier?.rawValue == settingsWindowIdentifier
                || knownTabTitles.contains($0.title)
        }) else { return }

        let toolbarHeight = window.frame.height - window.contentLayoutRect.height
        guard toolbarHeight > 0 else { return }
        let newSize = NSSize(width: width, height: height + toolbarHeight)
        var frame = window.frame
        frame.origin.y += frame.size.height - newSize.height
        frame.size = newSize
        window.setFrame(frame, display: true, animate: animate)
    }
}

private struct GeneralSettingsPane: View {
    @ObservedObject var sessionController: SessionController

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 16) {
                SettingsSection(contentSpacing: 12) {
                    Text("System")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)

                    PreferenceToggleRow(
                        title: "Start at Login",
                        subtitle: "Automatically opens Vodex when you start your Mac.",
                        binding: Binding(
                            get: { self.sessionController.launchAtLoginState == .enabled },
                            set: { self.sessionController.setLaunchAtLoginEnabled($0) }
                        )
                    )
                    .disabled(self.sessionController.launchAtLoginState == .unavailable)

                    if self.sessionController.launchAtLoginState == .requiresApproval {
                        Text("macOS still needs approval in Login Items before Vodex can launch automatically.")
                            .font(.footnote)
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)

                        Button("Open Login Items Settings") {
                            self.sessionController.openLoginItemsSettings()
                        }
                        .buttonStyle(.bordered)
                    }
                }

                Divider()

                SettingsSection(contentSpacing: 10) {
                    Text("Status")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)

                    SettingsValueRow(title: "Launch status", value: self.sessionController.launchAtLoginState.rawValue.capitalized)
                    SettingsValueRow(title: "Auth", value: self.sessionController.authStatus.title, tone: self.authTone)
                    SettingsValueRow(title: "Compatibility", value: self.sessionController.backendCompatibilityState.title, tone: self.compatibilityTone)
                    SettingsValueRow(title: "Shortcut status", value: self.sessionController.menuStatusText, tone: self.sessionTone)

                    if let backendMessage = self.sessionController.backendMessage,
                       !backendMessage.isEmpty
                    {
                        Text(backendMessage)
                            .font(.footnote)
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Divider()

                SettingsSection(contentSpacing: 10) {
                    Text("Actions")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)

                    HStack {
                        Button("Recheck Backend") {
                            Task { await self.sessionController.recheckBackend() }
                        }
                        .buttonStyle(.borderedProminent)

                        Spacer()
                    }
                }

                Divider()

                SettingsSection(contentSpacing: 6) {
                    Text("About")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)

                    HStack(alignment: .center, spacing: 12) {
                        Image(nsImage: NSApp.applicationIconImage)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Vodex")
                                .font(.body.weight(.semibold))
                            Text("Private Codex-powered dictation from the menu bar.")
                                .font(.footnote)
                                .foregroundStyle(.tertiary)
                            Text("Version \(self.appVersion)")
                                .font(.footnote)
                                .foregroundStyle(.tertiary)
                        }

                        Spacer()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    private var authTone: SettingsTone {
        switch self.sessionController.authStatus {
        case .healthy:
            .success
        case .backendUnavailable:
            .warning
        case .missingAuth, .needsRelogin, .noCodexEntitlement, .quotaExhausted:
            .error
        }
    }

    private var compatibilityTone: SettingsTone {
        switch self.sessionController.backendCompatibilityState {
        case .healthy:
            .success
        case .serviceUnavailable:
            .warning
        case .incompatible:
            .error
        }
    }

    private var sessionTone: SettingsTone {
        switch self.sessionController.sessionState {
        case .idle:
            .neutral
        case .recording, .transcribing:
            .info
        case .success:
            .success
        case .nothingTranscribed:
            .warning
        case .error:
            .error
        }
    }
}

private struct DictationSettingsPane: View {
    @ObservedObject var sessionController: SessionController

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 16) {
                SettingsSection(contentSpacing: 12) {
                    Text("Shortcut")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)

                    SettingsValueRow(title: "Current shortcut", value: self.sessionController.holdKey.displayName, tone: .info)

                    ShortcutRecorderView(shortcut: self.sessionController.holdKey) { shortcut in
                        self.sessionController.setHoldKey(shortcut)
                    }

                    Text("Use Fn Key, Right Option Key, or a custom shortcut with modifiers. Bare typing keys remain blocked.")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider()

                SettingsSection(contentSpacing: 12) {
                    Text("Microphone")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)

                    SettingsValueRow(title: "Selected input", value: self.selectedMicrophoneName)

                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Input device")
                                .font(.body)
                            Text("Choose which microphone Vodex should use for hold-to-talk recording.")
                                .font(.footnote)
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Picker(
                            "Input device",
                            selection: Binding(
                                get: { self.sessionController.selectedMicrophoneID ?? "default" },
                                set: { newValue in
                                    self.sessionController.setSelectedMicrophoneID(newValue == "default" ? nil : newValue)
                                }
                            )
                        ) {
                            Text("System Default").tag("default")
                            ForEach(self.sessionController.availableMicrophones) { device in
                                Text(device.name).tag(device.id)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(maxWidth: 220)
                    }

                    Button("Refresh Microphones") {
                        self.sessionController.refreshAvailableMicrophones()
                    }
                    .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    private var selectedMicrophoneName: String {
        if let selectedMicrophoneID = self.sessionController.selectedMicrophoneID,
           let matchingDevice = self.sessionController.availableMicrophones.first(where: { $0.id == selectedMicrophoneID })
        {
            return matchingDevice.name
        }
        return "System Default"
    }
}

private struct PermissionsSettingsPane: View {
    @ObservedObject var sessionController: SessionController

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 16) {
                SettingsSection(contentSpacing: 14) {
                    Text("Privacy Access")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)

                    SettingsPermissionRow(
                        title: "Microphone",
                        description: "Needed to capture hold-to-talk audio.",
                        state: self.sessionController.permissions.microphone
                    ) {
                        self.sessionController.requestPermission(.microphone)
                    } openSettings: {
                        self.sessionController.openSystemSettings(for: .microphone)
                    }

                    Divider()

                    SettingsPermissionRow(
                        title: "Input Monitoring",
                        description: "Needed to detect global shortcuts such as Fn, Right Option, and custom key combos.",
                        state: self.sessionController.permissions.listen
                    ) {
                        self.sessionController.requestPermission(.listen)
                    } openSettings: {
                        self.sessionController.openSystemSettings(for: .listen)
                    }

                    Divider()

                    SettingsPermissionRow(
                        title: "Accessibility",
                        description: "Needed to post one synthetic paste into the focused text field.",
                        state: self.sessionController.permissions.post
                    ) {
                        self.sessionController.requestPermission(.post)
                    } openSettings: {
                        self.sessionController.openSystemSettings(for: .post)
                    }
                }

                Divider()

                SettingsSection(contentSpacing: 8) {
                    Text("Notes")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)

                    Text("Vodex requires Input Monitoring because it listens globally for your shortcut, and Accessibility because insertion is done with one synthetic paste.")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("If macOS shows a permission as granted but Vodex still cannot use it, reopen the privacy pane once and restart the app.")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }
}

private struct AdvancedSettingsPane: View {
    @ObservedObject var sessionController: SessionController

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 16) {
                SettingsSection(contentSpacing: 12) {
                    Text("Transcript")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)

                    Text(self.lastTranscriptPreview)
                        .font(.body)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Color(nsColor: .textBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .textSelection(.enabled)

                    Button("Copy Last Transcript") {
                        self.sessionController.copyLastTranscript()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(self.sessionController.lastTranscript.isEmpty)
                }

                Divider()

                SettingsSection(contentSpacing: 10) {
                    Text("Maintenance")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)

                    HStack(spacing: 10) {
                        Button("Recheck Backend") {
                            Task { await self.sessionController.recheckBackend() }
                        }
                        .buttonStyle(.borderedProminent)

                        Button("Export Diagnostics") {
                            self.sessionController.exportDiagnostics()
                        }
                        .buttonStyle(.bordered)

                        Button("Rerun Setup") {
                            self.sessionController.rerunSetup()
                        }
                        .buttonStyle(.bordered)
                    }

                    Text("Diagnostics exclude raw transcript text, audio data, and token strings.")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                }

                Divider()

                SettingsSection(contentSpacing: 10) {
                    HStack {
                        Spacer()
                        Button("Quit Vodex") {
                            NSApp.terminate(nil)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    private var lastTranscriptPreview: String {
        let transcript = self.sessionController.lastTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !transcript.isEmpty else {
            return "No transcript stored yet. This becomes the manual fallback when paste is blocked."
        }
        return transcript
    }
}

private enum SettingsTone {
    case neutral
    case info
    case success
    case warning
    case error

    var color: Color {
        switch self {
        case .neutral:
            .secondary
        case .info:
            .accentColor
        case .success:
            .green
        case .warning:
            .orange
        case .error:
            .red
        }
    }
}

private struct PreferenceToggleRow: View {
    let title: String
    let subtitle: String?
    @Binding var binding: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5.4) {
            Toggle(isOn: self.$binding) {
                Text(self.title)
                    .font(.body)
            }
            .toggleStyle(.checkbox)

            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct SettingsSection<Content: View>: View {
    let title: String?
    let caption: String?
    let contentSpacing: CGFloat
    private let content: () -> Content

    init(
        title: String? = nil,
        caption: String? = nil,
        contentSpacing: CGFloat = 14,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.caption = caption
        self.contentSpacing = contentSpacing
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title, !title.isEmpty {
                Text(title)
                    .font(.subheadline.weight(.semibold))
            }
            if let caption {
                Text(caption)
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: self.contentSpacing) {
                self.content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct SettingsValueRow: View {
    let title: String
    let value: String
    var tone: SettingsTone = .neutral

    var body: some View {
        HStack(spacing: 10) {
            Text(self.title)
                .font(.body)
            Spacer()
            Circle()
                .fill(self.tone.color)
                .frame(width: 7, height: 7)
            Text(self.value)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
        }
    }
}

private struct SettingsPermissionRow: View {
    let title: String
    let description: String
    let state: PermissionState
    let request: () -> Void
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(self.title)
                        .font(.body)
                    Text(self.description)
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                SettingsValueRow(title: "", value: self.state.title, tone: self.tone(for: self.state))
                    .frame(width: 110, alignment: .trailing)
            }

            HStack(spacing: 10) {
                Button("Request") {
                    self.request()
                }
                .buttonStyle(.borderedProminent)

                Button("Open System Settings") {
                    self.openSettings()
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func tone(for permissionState: PermissionState) -> SettingsTone {
        switch permissionState {
        case .granted:
            .success
        case .requestable, .unknown:
            .warning
        case .denied, .restartRequired:
            .error
        }
    }
}
