import Carbon
import SwiftUI

private enum ShortcutChoice: String, CaseIterable, Identifiable {
    case fnKey
    case rightOption
    case custom

    var id: String { self.rawValue }

    var title: String {
        switch self {
        case .fnKey:
            "Fn Key"
        case .rightOption:
            "Right Option Key"
        case .custom:
            "Custom Shortcut"
        }
    }
}

struct ShortcutRecorderView: View {
    let shortcut: HoldKey
    let onShortcutRecorded: (HoldKey) -> Void

    @State private var draftShortcut: HoldKey?
    @State private var isRecording = false
    @State private var validationMessage: String?
    @State private var localMonitor: Any?
    @State private var previewTokens: [String]?
    @State private var pressedModifierKeyCodes: Set<UInt16> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("Shortcut Type", selection: self.shortcutChoiceBinding) {
                ForEach(ShortcutChoice.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .pickerStyle(.radioGroup)

            HStack(alignment: .center, spacing: 12) {
                ShortcutKeyRow(tokens: self.displayedTokens)

                Spacer(minLength: 0)

                Text(self.statusLabel)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if self.currentChoice == .custom {
                HStack(spacing: 10) {
                    Button(self.customPrimaryButtonTitle) {
                        self.handleCustomPrimaryAction()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(self.isRecording && !self.hasPendingChanges)

                    Button("Use Suggested") {
                        self.stopRecording(clearValidation: false)
                        self.validationMessage = nil
                        self.setDraftShortcut(.defaultCustomShortcut)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(false)

                    if self.isRecording || self.hasPendingChanges {
                        Button(self.customSecondaryButtonTitle) {
                            self.handleCustomSecondaryAction()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                    }
                }
            } else {
                HStack(spacing: 10) {
                    Button("Done") {
                        self.commitDraft()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(self.isRecording || !self.hasPendingChanges)

                    if self.hasPendingChanges {
                        Button("Discard") {
                            self.discardDraft()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .disabled(self.isRecording)
                    }
                }
            }

            if let validationMessage = self.validationMessage {
                Label(validationMessage, systemImage: "exclamationmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
            } else if self.isRecording {
                Label(
                    "Press different shortcut combos to keep updating the draft. Nothing is saved until you click Done. Escape exits capture.",
                    systemImage: "keyboard.fill"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            } else if self.hasPendingChanges {
                Label(
                    "Shortcut updated locally. Click Done to save it.",
                    systemImage: "checkmark.circle"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            } else if self.shortcut.usesFnKey {
                Label(
                    "If Fn opens the Emoji picker, change System Settings > Keyboard > Press fn key to > Do Nothing.",
                    systemImage: "info.circle.fill"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            } else {
                Label(
                    "Use Fn, Right Option, or record a custom shortcut with any modifier mix.",
                    systemImage: "info.circle.fill"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
        .onDisappear {
            self.stopRecording(clearValidation: false)
        }
        .onAppear {
            self.draftShortcut = self.shortcut
        }
        .onChange(of: self.shortcut) { oldValue, newValue in
            if self.draftShortcut == nil || self.draftShortcut == oldValue {
                self.draftShortcut = newValue
            }
        }
    }

    private var currentChoice: ShortcutChoice {
        switch self.effectiveShortcut.preset {
        case .fnKey:
            .fnKey
        case .rightOption:
            .rightOption
        case nil:
            .custom
        }
    }

    private var effectiveShortcut: HoldKey {
        self.draftShortcut ?? self.shortcut
    }

    private var displayedTokens: [String] {
        if let previewTokens = self.previewTokens, !previewTokens.isEmpty {
            return previewTokens
        }
        return self.effectiveShortcut.displayTokens
    }

    private var hasPendingChanges: Bool {
        self.effectiveShortcut != self.shortcut
    }

    private var statusLabel: String {
        if self.isRecording {
            return "Editing draft"
        }
        if self.hasPendingChanges {
            return "Pending shortcut"
        }
        return "Active shortcut"
    }

    private var customPrimaryButtonTitle: String {
        if self.isRecording || self.hasPendingChanges {
            return "Done"
        }
        return "Change Custom Shortcut"
    }

    private var customSecondaryButtonTitle: String {
        if self.hasPendingChanges {
            return "Discard"
        }
        return "Cancel"
    }

    private var shortcutChoiceBinding: Binding<ShortcutChoice> {
        Binding(
            get: { self.currentChoice },
            set: { choice in
                self.stopRecording(clearValidation: false)
                self.validationMessage = nil

                switch choice {
                case .fnKey:
                    self.setDraftShortcut(.fnShortcut)
                case .rightOption:
                    self.setDraftShortcut(.rightOptionShortcut)
                case .custom:
                    let customShortcut = self.effectiveShortcut.isCustom ? self.effectiveShortcut : .defaultCustomShortcut
                    self.setDraftShortcut(customShortcut)
                }
            }
        )
    }

    private func beginRecording() {
        self.stopRecording(clearValidation: false)
        self.validationMessage = nil
        self.isRecording = true
        self.previewTokens = nil
        self.pressedModifierKeyCodes = []

        self.localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { event in
            switch event.type {
            case .flagsChanged:
                self.pressedModifierKeyCodes = HoldKey.updatedPressedModifierKeyCodes(
                    self.pressedModifierKeyCodes,
                    with: event
                )
                self.previewTokens = HoldKey.previewModifierDisplayTokens(
                    for: self.pressedModifierKeyCodes
                )
                self.validationMessage = nil
                return nil

            case .keyDown:
                if event.keyCode == UInt16(kVK_Escape) {
                    self.stopRecording(clearValidation: false)
                    return nil
                }

                if let previewTokens = HoldKey.previewDisplayTokens(
                    for: event,
                    pressedModifierKeyCodes: self.pressedModifierKeyCodes
                ) {
                    self.previewTokens = previewTokens
                }

                do {
                    let shortcut = try HoldKey.make(from: event)
                    self.validationMessage = nil
                    self.setDraftShortcut(shortcut)
                    self.previewTokens = shortcut.displayTokens
                    self.pressedModifierKeyCodes = []
                } catch {
                    self.validationMessage = error.localizedDescription
                }
                return nil

            default:
                return event
            }
        }
    }

    private func stopRecording(clearValidation: Bool) {
        self.isRecording = false
        self.previewTokens = nil
        self.pressedModifierKeyCodes = []
        if clearValidation {
            self.validationMessage = nil
        }
        if let localMonitor = self.localMonitor {
            NSEvent.removeMonitor(localMonitor)
        }
        self.localMonitor = nil
    }

    private func setDraftShortcut(_ shortcut: HoldKey) {
        self.draftShortcut = shortcut
    }

    private func handleCustomPrimaryAction() {
        if self.isRecording || self.hasPendingChanges {
            self.commitDraft()
            return
        }
        self.beginRecording()
    }

    private func handleCustomSecondaryAction() {
        if self.hasPendingChanges {
            self.discardDraft()
            return
        }
        self.stopRecording(clearValidation: false)
    }

    private func commitDraft() {
        guard let draftShortcut = self.draftShortcut else { return }
        self.stopRecording(clearValidation: true)
        self.onShortcutRecorded(draftShortcut)
    }

    private func discardDraft() {
        self.stopRecording(clearValidation: false)
        self.validationMessage = nil
        self.draftShortcut = self.shortcut
    }
}
